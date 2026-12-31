package java.ee.forgr.capacitor.ricoh.camera;

import android.graphics.Bitmap;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Thread-safe static frame bus distributing decoded Ricoh 360 live preview {@link Bitmap}
 * frames from {@link Ricoh360CameraPlugin} to active {@code Ricoh360SurfaceProducer} instances.
 */
public final class Ricoh360FrameBus {

    public interface FrameListener {
        void onFrame(@NonNull Bitmap bitmap);
    }

    private static final CopyOnWriteArrayList<FrameListener> LISTENERS = new CopyOnWriteArrayList<>();

    @Nullable
    private static volatile Bitmap latestFrame;

    private Ricoh360FrameBus() {}

    public static void addListener(@NonNull FrameListener listener) {
        LISTENERS.addIfAbsent(listener);
    }

    public static void removeListener(@NonNull FrameListener listener) {
        LISTENERS.remove(listener);
    }

    static void clearLatestFrame() {
        latestFrame = null;
    }

    public static void publish(@Nullable Bitmap bitmap) {
        if (bitmap == null || bitmap.isRecycled()) {
            return;
        }
        latestFrame = bitmap;
        for (FrameListener listener : LISTENERS) {
            try {
                listener.onFrame(bitmap);
            } catch (Throwable ignored) {
                // Keep delivering frames to other listeners and the preview view
            }
        }
    }

    @Nullable
    public static Bitmap getLatestFrame() {
        Bitmap frame = latestFrame;
        if (frame != null && !frame.isRecycled()) {
            return frame;
        }
        return null;
    }
}
