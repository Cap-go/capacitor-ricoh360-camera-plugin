package java.ee.forgr.capacitor.ricoh.camera;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Rect;
import android.os.Build;
import android.util.Log;
import android.view.Surface;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import app.capgo.nativesurface.core.NativeSurfaceConfig;
import app.capgo.nativesurface.core.NativeSurfaceProducer;
import app.capgo.nativesurface.core.SurfaceInputEvent;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;
import kotlin.Unit;
import kotlin.jvm.functions.Function0;

/**
 * Mode A GPU-to-Canvas live 360° preview producer ({@code ricoh360-preview}) for
 * {@code @capgo/capacitor-native-surface}.
 *
 * <p>Draws incoming decoded {@link Bitmap} frames from {@link Ricoh360FrameBus} (and/or an
 * optional direct HTTP MJPEG stream URL from {@code options["url"]}) directly onto the hardware
 * {@code MediaCodec} {@link Surface}.
 */
public class Ricoh360SurfaceProducer implements NativeSurfaceProducer {

    private static final String TAG = "Ricoh360Surface";
    private static final String PRODUCER_TYPE = "ricoh360-preview";
    private static final int MAX_STREAM_BUFFER_BYTES = 8 * 1024 * 1024;

    private final AtomicBoolean running = new AtomicBoolean(false);
    private final AtomicBoolean drawScheduled = new AtomicBoolean(false);
    private final AtomicReference<Bitmap> pendingBitmap = new AtomicReference<>();
    private final AtomicReference<Bitmap> lastDrawnBitmap = new AtomicReference<>();
    private final Object streamLock = new Object();
    private String streamState = "idle";
    private String streamError;
    private final Paint drawPaint = new Paint(Paint.FILTER_BITMAP_FLAG);

    @Nullable
    private volatile NativeSurfaceConfig config;

    @Nullable
    private volatile Surface inputSurface;

    @Nullable
    private volatile Function0<Unit> onFrameSubmitted;

    @NonNull
    private volatile String fitMode = "fill";

    @Nullable
    private ExecutorService renderExecutor;

    @Nullable
    private Thread directStreamThread;

    @Nullable
    private volatile HttpURLConnection directStreamConnection;

    @Nullable
    private volatile Object directStreamToken;

    private final Ricoh360FrameBus.FrameListener frameListener = this::enqueueBitmap;

    @NonNull
    @Override
    public String getProducerType() {
        return PRODUCER_TYPE;
    }

    @Override
    public void start(@NonNull NativeSurfaceConfig config, @NonNull Surface inputSurface, @NonNull Function0<Unit> onFrameSubmitted) {
        stop();
        this.config = config;
        this.inputSurface = inputSurface;
        this.onFrameSubmitted = onFrameSubmitted;

        Map<String, String> options = config.getOptions();
        String fit = options.get("fit");
        this.fitMode = fit != null ? fit.toLowerCase(Locale.ROOT) : "fill";

        this.renderExecutor = Executors.newSingleThreadExecutor((runnable) -> {
            Thread thread = new Thread(runnable, "Ricoh360Surface-Render");
            thread.setDaemon(true);
            return thread;
        });
        this.running.set(true);

        Ricoh360FrameBus.addListener(frameListener);
        Bitmap latest = Ricoh360FrameBus.getLatestFrame();
        if (latest != null) {
            enqueueBitmap(latest);
        }

        String url = options.get("url");
        if (url != null && !url.trim().isEmpty()) {
            if (!startDirectStream(url.trim(), options.get("method"))) {
                synchronized (streamLock) {
                    streamState = "error";
                    streamError = "Invalid stream URL";
                }
            }
        }
    }

    @Override
    public void stop() {
        running.set(false);
        Ricoh360FrameBus.removeListener(frameListener);
        stopDirectStream();

        pendingBitmap.set(null);
        lastDrawnBitmap.set(null);
        drawScheduled.set(false);

        ExecutorService executor = renderExecutor;
        renderExecutor = null;
        if (executor != null) {
            executor.shutdownNow();
        }

        inputSurface = null;
        onFrameSubmitted = null;
        config = null;
    }

    @Override
    public void handleInput(@NonNull SurfaceInputEvent event) {
        // 360° camera projection interaction is handled in DOM/WebGL or via commands
    }

    @Nullable
    @Override
    public Map<String, Object> handleCommand(@NonNull String command, @NonNull Map<String, String> payload) {
        switch (command) {
            case "setUrl":
            case "connect": {
                String url = payload.get("url");
                if (url == null || url.trim().isEmpty()) {
                    return Collections.singletonMap("connected", false);
                }
                String trimmed = url.trim();
                if (!startDirectStream(trimmed, payload.get("method"))) {
                    return Collections.singletonMap("connected", false);
                }
                Map<String, Object> res = new HashMap<>();
                res.put("connected", true);
                res.put("url", trimmed);
                return res;
            }
            case "getStatus":
                synchronized (streamLock) {
                    Map<String, Object> status = new HashMap<>();
                    status.put("state", streamState);
                    if (streamError != null) {
                        status.put("error", streamError);
                    }
                    return status;
                }
            case "disconnect":
            case "stopStream": {
                stopDirectStream();
                return Collections.singletonMap("connected", false);
            }
            case "refresh":
            case "requestKeyFrame": {
                Bitmap frame = lastDrawnBitmap.get();
                if (frame == null) {
                    frame = Ricoh360FrameBus.getLatestFrame();
                }
                if (frame != null) {
                    enqueueBitmap(frame);
                }
                return Collections.singletonMap("ok", true);
            }
            default:
                return null;
        }
    }

    private void enqueueBitmap(@NonNull Bitmap bitmap) {
        if (!running.get() || bitmap.isRecycled()) {
            return;
        }
        pendingBitmap.set(bitmap);
        lastDrawnBitmap.set(bitmap);
        if (drawScheduled.compareAndSet(false, true)) {
            ExecutorService executor = renderExecutor;
            if (executor != null && !executor.isShutdown()) {
                try {
                    executor.execute(this::drainBitmaps);
                } catch (Throwable ignored) {
                    drawScheduled.set(false);
                }
            } else {
                drawScheduled.set(false);
            }
        }
    }

    private void drainBitmaps() {
        try {
            while (running.get()) {
                Bitmap next = pendingBitmap.getAndSet(null);
                if (next == null) {
                    drawScheduled.set(false);
                    // Re-check in case a frame arrived between getAndSet(null) and drawScheduled.set(false)
                    if (pendingBitmap.get() != null && drawScheduled.compareAndSet(false, true)) {
                        continue;
                    }
                    return;
                }
                if (!next.isRecycled()) {
                    drawBitmapToSurface(next);
                }
            }
        } finally {
            drawScheduled.set(false);
        }
    }

    private void drawBitmapToSurface(@NonNull Bitmap bitmap) {
        Surface targetSurface = inputSurface;
        if (!running.get() || targetSurface == null || !targetSurface.isValid() || bitmap.isRecycled()) {
            return;
        }

        Canvas canvas = null;
        boolean posted = false;
        try {
            canvas = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M ? targetSurface.lockHardwareCanvas() : targetSurface.lockCanvas(null);
            if (canvas != null) {
                int dstW = canvas.getWidth();
                int dstH = canvas.getHeight();
                int srcW = bitmap.getWidth();
                int srcH = bitmap.getHeight();
                if (dstW > 0 && dstH > 0 && srcW > 0 && srcH > 0) {
                    Rect srcRect = new Rect(0, 0, srcW, srcH);
                    Rect dstRect = computeDestinationRect(srcW, srcH, dstW, dstH, fitMode);
                    if (!"fill".equals(fitMode)) {
                        canvas.drawColor(Color.BLACK);
                    }
                    canvas.drawBitmap(bitmap, srcRect, dstRect, drawPaint);
                }
            }
        } catch (Throwable t) {
            Log.w(TAG, "Failed to draw Ricoh360 frame to surface", t);
        } finally {
            if (canvas != null) {
                try {
                    targetSurface.unlockCanvasAndPost(canvas);
                    posted = true;
                } catch (Throwable ignored) {
                    // Surface may have been torn down while stopping
                }
            }
        }

        if (posted) {
            Function0<Unit> callback = onFrameSubmitted;
            if (callback != null) {
                callback.invoke();
            }
        }
    }

    @NonNull
    static Rect computeDestinationRect(int srcW, int srcH, int dstW, int dstH, @NonNull String fit) {
        if ("contain".equals(fit)) {
            float scale = Math.min((float) dstW / srcW, (float) dstH / srcH);
            int w = Math.max(1, Math.round(srcW * scale));
            int h = Math.max(1, Math.round(srcH * scale));
            int left = (dstW - w) / 2;
            int top = (dstH - h) / 2;
            return new Rect(left, top, left + w, top + h);
        }
        if ("cover".equals(fit)) {
            float scale = Math.max((float) dstW / srcW, (float) dstH / srcH);
            int w = Math.max(1, Math.round(srcW * scale));
            int h = Math.max(1, Math.round(srcH * scale));
            int left = (dstW - w) / 2;
            int top = (dstH - h) / 2;
            return new Rect(left, top, left + w, top + h);
        }
        return new Rect(0, 0, dstW, dstH);
    }

    private boolean startDirectStream(@NonNull String urlString, @Nullable String method) {
        final URL url;
        try {
            URI uri = new URI(urlString);
            if (
                uri.getHost() == null ||
                uri.getPort() > 65535 ||
                !("http".equalsIgnoreCase(uri.getScheme()) || "https".equalsIgnoreCase(uri.getScheme()))
            ) {
                return false;
            }
            url = uri.toURL();
        } catch (Exception invalidUrl) {
            return false;
        }
        synchronized (streamLock) {
            if (!running.get()) {
                return false;
            }
            stopDirectStream();
            Object token = new Object();
            directStreamToken = token;
            streamState = "connecting";
            directStreamThread = new Thread(() -> runDirectStreamLoop(token, url, method), "Ricoh360Surface-MJPEG");
            directStreamThread.setDaemon(true);
            directStreamThread.start();
            return true;
        }
    }

    private void failStream(Object token, String error) {
        synchronized (streamLock) {
            if (directStreamToken == token) {
                streamState = "error";
                streamError = error;
            }
        }
    }

    private void stopDirectStream() {
        HttpURLConnection connection;
        Thread thread;
        synchronized (streamLock) {
            directStreamToken = null;
            streamState = "idle";
            streamError = null;
            connection = directStreamConnection;
            directStreamConnection = null;
            thread = directStreamThread;
            directStreamThread = null;
        }
        if (connection != null) {
            Thread disconnectThread = new Thread(connection::disconnect, "Ricoh360Surface-Disconnect");
            disconnectThread.setDaemon(true);
            disconnectThread.start();
        }
        if (thread != null) {
            thread.interrupt();
        }
    }

    private void runDirectStreamLoop(@NonNull Object token, @NonNull URL initialUrl, @Nullable String method) {
        HttpURLConnection connection = null;
        try {
            String explicitMethod = method != null ? method.toUpperCase(Locale.ROOT) : null;
            String path = initialUrl.getPath() != null ? initialUrl.getPath().replaceAll("^/+|/+$", "") : "";
            boolean isOscRoot = path.isEmpty();
            boolean isOscExecute = path.endsWith("osc/commands/execute");
            boolean useOscPost = !"GET".equals(explicitMethod) && (isOscRoot || isOscExecute);

            URL targetUrl = initialUrl;
            if (useOscPost && isOscRoot) {
                targetUrl = new URL(initialUrl, "/osc/commands/execute");
            }

            connection = (HttpURLConnection) targetUrl.openConnection();
            synchronized (streamLock) {
                if (directStreamToken != token || !running.get()) {
                    return;
                }
                directStreamConnection = connection;
            }

            connection.setConnectTimeout(10_000);
            connection.setReadTimeout(10_000);
            if (useOscPost) {
                connection.setRequestMethod("POST");
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                connection.setRequestProperty("Accept", "application/json");
                connection.setDoOutput(true);
                byte[] payload = "{\"name\":\"camera.getLivePreview\"}".getBytes(StandardCharsets.UTF_8);
                try (OutputStream os = connection.getOutputStream()) {
                    os.write(payload);
                }
            } else {
                connection.setRequestMethod(explicitMethod != null ? explicitMethod : "GET");
            }

            if (directStreamToken != token || !running.get()) {
                return;
            }

            int responseCode = connection.getResponseCode();
            if (responseCode < 200 || responseCode >= 300) {
                failStream(token, "HTTP " + responseCode);
                return;
            }

            try (InputStream inputStream = connection.getInputStream()) {
                readMjpegFrames(token, inputStream);
                failStream(token, "Stream ended");
            }
        } catch (Throwable t) {
            if (running.get() && directStreamToken == token) {
                failStream(token, t.getClass().getSimpleName());
                Log.w(TAG, "Direct MJPEG stream error", t);
            }
        } finally {
            if (connection != null) {
                synchronized (streamLock) {
                    if (directStreamConnection == connection) {
                        directStreamConnection = null;
                    }
                }
                try {
                    connection.disconnect();
                } catch (Throwable ignored) {}
            }
        }
    }

    private void readMjpegFrames(@NonNull Object token, @NonNull InputStream inputStream) throws Exception {
        ByteArrayOutputStream buffer = new ByteArrayOutputStream(65_536);
        byte[] chunk = new byte[8192];
        BitmapFactory.Options decodeOptions = new BitmapFactory.Options();
        decodeOptions.inPreferredConfig = Bitmap.Config.ARGB_8888;

        int bytesRead;
        while (directStreamToken == token && running.get() && (bytesRead = inputStream.read(chunk)) != -1) {
            if (buffer.size() + bytesRead > MAX_STREAM_BUFFER_BYTES) {
                buffer.reset();
            }
            buffer.write(chunk, 0, bytesRead);
            byte[] data = buffer.toByteArray();

            int offset = 0;
            while (offset < data.length - 1) {
                int startIndex = findMarker(data, offset, (byte) 0xFF, (byte) 0xD8);
                if (startIndex == -1) {
                    offset = Math.max(0, data.length - 1);
                    break;
                }
                int endIndex = findMarker(data, startIndex + 2, (byte) 0xFF, (byte) 0xD9);
                if (endIndex == -1) {
                    offset = startIndex;
                    break;
                }

                int frameEndExclusive = endIndex + 2;
                byte[] jpegBytes = Arrays.copyOfRange(data, startIndex, frameEndExclusive);
                Bitmap bitmap = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.length, decodeOptions);
                if (bitmap != null) {
                    synchronized (streamLock) {
                        if (directStreamToken != token) {
                            return;
                        }
                        streamState = "streaming";
                        streamError = null;
                        enqueueBitmap(bitmap);
                    }
                } else {
                    failStream(token, "Invalid JPEG frame");
                }
                offset = frameEndExclusive;
            }

            buffer.reset();
            if (offset < data.length) {
                buffer.write(data, offset, data.length - offset);
            }
        }
    }

    private static int findMarker(@NonNull byte[] data, int fromIndex, byte first, byte second) {
        for (int i = Math.max(0, fromIndex); i < data.length - 1; i++) {
            if (data[i] == first && data[i + 1] == second) {
                return i;
            }
        }
        return -1;
    }
}
