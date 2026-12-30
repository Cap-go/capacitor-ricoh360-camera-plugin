import { NativeSurfaceClient } from '@capgo/capacitor-native-surface';
import type { SurfaceTelemetry } from '@capgo/capacitor-native-surface';

export type Ricoh360PreviewSurfaceFit = 'fill' | 'contain' | 'cover';

export interface Ricoh360PreviewSurfaceOptions {
  /**
   * Optional Ricoh Theta camera base URL (for example `'http://192.168.1.1'`) or a direct
   * HTTP MJPEG stream URL. When omitted, frames are received from `Ricoh360Camera.livePreview()`.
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
   * @default true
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
   * Called on transport or decoder error.
   */
  onError?: (error: Error) => void;
}

/**
 * GPU-to-Canvas live 360° preview surface powered by `@capgo/capacitor-native-surface` (Mode A).
 *
 * Streams hardware-encoded Ricoh Theta MJPEG live preview frames directly into a standard DOM
 * `<canvas>` (`producer: 'ricoh360-preview'`), eliminating the transparent-WebView hack and
 * enabling CSS clipping, modals, overlays, and WebGL 360° sphere projection in the DOM.
 */
export class Ricoh360PreviewSurface {
  public readonly surfaceId: string;

  private readonly canvas: HTMLCanvasElement;
  private readonly options: Ricoh360PreviewSurfaceOptions;

  private client: NativeSurfaceClient | null = null;
  private _url: string | undefined;
  private _method: 'POST' | 'GET' | undefined;
  private _running = false;
  private _lastTelemetry: SurfaceTelemetry | null = null;

  constructor(canvas: HTMLCanvasElement, options: Ricoh360PreviewSurfaceOptions = {}) {
    this.canvas = canvas;
    this.options = options;
    this.surfaceId = options.surfaceId ?? `ricoh360_preview_${Math.random().toString(36).slice(2, 10)}`;
    this._url = options.url;
    this._method = options.method;
  }

  public get isRunning(): boolean {
    return this._running;
  }

  public get url(): string | undefined {
    return this._url;
  }

  public get lastTelemetry(): SurfaceTelemetry | null {
    return this._lastTelemetry;
  }

  public async start(): Promise<void> {
    if (this._running) {
      return;
    }
    this._running = true;

    const producerOptions: Record<string, string> = {
      ...this.options.options,
      fit: this.options.fit ?? 'fill',
    };
    if (this._url) {
      producerOptions.url = this._url;
    }
    if (this._method) {
      producerOptions.method = this._method;
    }

    try {
      const client = new NativeSurfaceClient(this.canvas, {
        surfaceId: this.surfaceId,
        producer: 'ricoh360-preview',
        width: this.options.width,
        height: this.options.height,
        fps: this.options.fps ?? 30,
        bitrate: this.options.bitrate ?? 8_000_000,
        alpha: false,
        useWorker: this.options.useWorker ?? true,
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
      this.client = client;
      await client.start();
    } catch (error) {
      this._running = false;
      this.client = null;
      throw error;
    }
  }

  public async stop(): Promise<void> {
    if (!this._running && !this.client) {
      return;
    }
    this._running = false;

    if (this.client) {
      const activeClient = this.client;
      this.client = null;
      await activeClient.stop();
    }
  }

  /**
   * Connect or switch the producer's direct HTTP MJPEG stream URL.
   */
  public async setUrl(url: string, method?: 'POST' | 'GET'): Promise<void> {
    this._url = url;
    this._method = method;

    if (this.client) {
      const payload: Record<string, string> = { url };
      if (method) {
        payload.method = method;
      }
      await this.client.sendCommand('setUrl', payload);
    }
  }

  /**
   * Stop the producer's direct HTTP MJPEG stream while continuing to receive frames
   * from `Ricoh360Camera.livePreview()`.
   */
  public async disconnectStream(): Promise<void> {
    this._url = undefined;
    this._method = undefined;

    if (this.client) {
      await this.client.sendCommand('disconnect');
    }
  }

  /**
   * Request a fresh keyframe and re-submit the latest decoded preview frame if available.
   */
  public async refresh(): Promise<void> {
    if (this.client) {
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
