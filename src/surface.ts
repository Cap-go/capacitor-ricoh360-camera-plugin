import type { NativeSurfaceClient, SurfaceTelemetry } from '@capgo/capacitor-native-surface';

export type Ricoh360PreviewSurfaceFit = 'fill' | 'contain' | 'cover';

export interface Ricoh360StreamStatus {
  state: 'idle' | 'connecting' | 'streaming' | 'error';
  error?: string;
}

export interface Ricoh360PreviewSurfaceOptions {
  /**
   * Optional Ricoh Theta camera base URL (for example `'http://192.168.1.1'`) or a direct
   * HTTP MJPEG stream URL. Omit to share frames from `Ricoh360Camera.livePreview()`.
   * In shared mode set `displayInFront: false` so the legacy native view stays behind the canvas.
   */
  url?: string;
  /**
   * Optional HTTP method override when connecting directly via `url`.
   * OSC base URLs and `/osc/commands/execute` default to `'POST'`; other URLs default to `'GET'`.
   */
  method?: 'POST' | 'GET';
  /**
   * How decoded frames are mapped onto the Android encoder surface.
   * `'fill'` preserves full equirectangular UV bounds for WebGL 360° projection.
   *
   * @default 'fill'
   */
  fit?: Ricoh360PreviewSurfaceFit;
  /**
   * Requested output width in physical pixels (even-aligned by the native encoder).
   */
  width?: number;
  /**
   * Requested output height in physical pixels (even-aligned by the native encoder).
   */
  height?: number;
  /**
   * Target frames per second.
   *
   * @default 30
   */
  fps?: number;
  /**
   * Target hardware H.264 bitrate in bits per second.
   *
   * @default 8000000
   */
  bitrate?: number;
  /**
   * Optional custom surface identifier.
   */
  surfaceId?: string;
  /**
   * Run WebSocket + WebCodecs + WebGL2 decoding inside an OffscreenCanvas worker when supported.
   *
   * A transferred canvas cannot be restarted. Use a fresh canvas for each worker session.
   * @default false
   */
  useWorker?: boolean;
  /**
   * Forward pointer/pinch events on the canvas back to the native producer.
   *
   * @default false
   */
  forwardInput?: boolean;
  /**
   * Automatically send resize packets on canvas CSS resize.
   * On iOS this overrides source sizing. Android keeps the encoder size fixed until restart.
   * Defaults to `false` so incoming Ricoh 360° frame dimensions stay stable.
   *
   * @default false
   */
  autoResize?: boolean;
  /**
   * Extra producer options forwarded to native `Ricoh360SurfaceProducer`.
   */
  options?: Record<string, string>;
  /**
   * Called ~2x/sec with live encode/decode FPS, bitrate, and latency telemetry.
   */
  onTelemetry?: (stats: SurfaceTelemetry) => void;
  /**
   * Called for surface transport or decoder errors. Use `getStatus()` for camera stream errors.
   */
  onError?: (error: Error) => void;
}

/**
 * GPU-to-Canvas live 360° preview surface powered by `@capgo/capacitor-native-surface` (Mode A).
 *
 * Streams hardware-encoded Ricoh Theta MJPEG live preview frames directly into a standard DOM
 * `<canvas>` (`producer: 'ricoh360-preview'`). Direct URL mode avoids a transparent WebView,
 * enabling CSS clipping, modals, overlays, and WebGL 360° sphere projection in the DOM.
 */
export class Ricoh360PreviewSurface {
  public readonly surfaceId: string;

  private readonly canvas: HTMLCanvasElement;
  private readonly options: Ricoh360PreviewSurfaceOptions;

  private client: NativeSurfaceClient | null = null;
  private _url: string | undefined;
  private _method: 'POST' | 'GET' | undefined;
  private lifecycle: Promise<void> = Promise.resolve();
  private _lastTelemetry: SurfaceTelemetry | null = null;

  constructor(canvas: HTMLCanvasElement, options: Ricoh360PreviewSurfaceOptions = {}) {
    this.canvas = canvas;
    this.options = options;
    this.surfaceId = options.surfaceId ?? `ricoh360_preview_${Math.random().toString(36).slice(2, 10)}`;
    this._url = options.url;
    this._method = options.method;
  }

  public get isRunning(): boolean {
    return this.client !== null;
  }

  public get url(): string | undefined {
    return this._url;
  }

  public get lastTelemetry(): SurfaceTelemetry | null {
    return this._lastTelemetry;
  }

  private schedule<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.lifecycle.then(operation);
    // Keep later operations usable after a failed operation.
    this.lifecycle = result.then(
      () => undefined,
      () => undefined,
    );
    return result;
  }

  public start(): Promise<void> {
    return this.schedule(() => this.startClient());
  }

  private async startClient(): Promise<void> {
    if (this.client) {
      return;
    }
    const { NativeSurfaceClient } = await import('@capgo/capacitor-native-surface');
    const producerOptions: Record<string, string> = {
      ...this.options.options,
      fit: this.options.fit ?? 'fill',
      sourceWidth: String(this.options.width == null),
      sourceHeight: String(this.options.height == null),
    };
    if (this._url) {
      producerOptions.url = this._url;
    }
    if (this._method) {
      producerOptions.method = this._method;
    }

    const client = new NativeSurfaceClient(this.canvas, {
      surfaceId: this.surfaceId,
      producer: 'ricoh360-preview',
      width: this.options.width,
      height: this.options.height,
      fps: this.options.fps ?? 30,
      bitrate: this.options.bitrate ?? 8_000_000,
      alpha: false,
      useWorker: this.options.useWorker ?? false,
      forwardInput: this.options.forwardInput ?? false,
      autoResize: this.options.autoResize ?? false,
      options: producerOptions,
      onTelemetry: (stats) => {
        this._lastTelemetry = stats;
        this.options.onTelemetry?.(stats);
      },
      onError: (err) => {
        this.options.onError?.(err);
      },
    });
    try {
      await client.start();
      this.client = client;
    } catch (error) {
      try {
        await client.stop();
      } catch {
        // Preserve the startup error even if releasing the partial pipeline fails.
      }
      throw error;
    }
  }

  public stop(): Promise<void> {
    return this.schedule(async () => {
      const client = this.client;
      this.client = null;
      await client?.stop();
    });
  }

  /**
   * Connect or switch the producer's direct HTTP MJPEG stream URL.
   * `connected` indicates native acceptance. Before start, a valid URL is saved and returns false.
   */
  public setUrl(url: string, method?: 'POST' | 'GET'): Promise<{ connected: boolean }> {
    return this.schedule(() => this.applyUrl(url, method));
  }

  private async applyUrl(url: string, method?: 'POST' | 'GET'): Promise<{ connected: boolean }> {
    url = url.trim();
    try {
      const parsed = new URL(url);
      if (!['http:', 'https:'].includes(parsed.protocol) || !/^https?:\/\/[^/]/i.test(url)) {
        return { connected: false };
      }
    } catch {
      return { connected: false };
    }

    if (this.client) {
      const payload: Record<string, string> = { url };
      if (method) {
        payload.method = method;
      }
      const { result } = await this.client.sendCommand('setUrl', payload);
      if (result?.connected !== true) {
        return { connected: false };
      }
    }
    this._url = url;
    this._method = method;
    return { connected: this.client !== null };
  }

  /** Direct camera stream status, independent of shared preview frames. */
  public async getStatus(): Promise<Ricoh360StreamStatus> {
    await this.lifecycle;
    if (!this.client) {
      return { state: 'idle' };
    }
    const { result } = await this.client.sendCommand('getStatus');
    const state = result?.state;
    if (state === 'idle' || state === 'connecting' || state === 'streaming' || state === 'error') {
      return typeof result?.error === 'string' ? { state, error: result.error } : { state };
    }
    throw new Error('Direct stream status unavailable');
  }

  /**
   * Stop the producer's direct HTTP MJPEG stream while continuing to receive frames
   * from `Ricoh360Camera.livePreview()`.
   */
  public disconnectStream(): Promise<void> {
    return this.schedule(async () => {
      this._url = undefined;
      this._method = undefined;
      await this.client?.sendCommand('disconnect');
    });
  }

  /**
   * Request a fresh keyframe and re-submit the latest decoded preview frame if available.
   */
  public async refresh(): Promise<void> {
    if (this.client) {
      this.client.requestKeyFrame();
      await this.client.sendCommand('refresh');
    }
  }

  /**
   * Request an immediate H.264 keyframe from the native encoder.
   */
  public requestKeyFrame(): void {
    this.client?.requestKeyFrame();
  }
}
