# @capgo/capacitor-ricoh360

Control Ricoh 360 cameras from your Capacitor app: live preview, photo capture, settings and file access.

<a href="https://capgo.app/?ref=plugin_ricoh360_camera_plugin"><img src="https://capgo.app/readme-banner.svg?repo=Cap-go/capacitor-ricoh360-camera-plugin" alt="Capgo - Build Capacitor apps with AI, ship updates instantly" /></a>

<div align="center">
  <p><b>Capgo</b>: push fixes to your Capacitor users in minutes, build signed iOS and Android apps without a Mac, and roll back in one click.</p>
  <h2><a href="https://capgo.app/register/?ref=plugin_ricoh360_camera_plugin">➡️ Get started for free</a></h2>
  <p>14-day free trial</p>
</div>

> 🤖 **Building with an AI coding agent?** Install [Capgo skills](https://capgo.app/skills/?ref=plugin_ricoh360_camera_plugin) so Claude Code, Codex, Cursor, Copilot, or Gemini CLI know how to install and use `@capgo/capacitor-ricoh360` in your Capacitor app: `npx skills add Cap-go/capgo-skills`. Then ask your agent: *"Add @capgo/capacitor-ricoh360 to my Capacitor app and wire it up."* [Agent setup guides](https://capgo.app/agents/?ref=plugin_ricoh360_camera_plugin) · [Hosted MCP](https://capgo.app/docs/ai/mcp/?ref=plugin_ricoh360_camera_plugin)

<p align="center">
  <img src="https://raw.githubusercontent.com/Cap-go/capacitor-ricoh360-camera-plugin/main/assets/github-social-preview.png" alt="@capgo/capacitor-ricoh360 for Capacitor apps" width="300" />
</p>

## Built and maintained with AI

We build, improve and fix our plugins with heavy use of AI, so issues usually get fixed in under a day and pull requests get feedback the same day. A human still reviews, tests and merges 50+ pull requests daily.

- Most plugin issues get a fix pull request the same day, often within a couple of hours, and are usually resolved in one to two days.
- Every pull request goes through our AI review system, usually within minutes.
- Our AI pre-checks tests, code review, conventions and security, then a human reviews, tests and merges.
- A human, Martin, reviews, tests and merges 50+ pull requests every day.
- In the last 90 days, 95% of plugin issues were resolved.

[Learn more about how we build with AI](https://capgo.app/docs/plugins/ai-engineering/)

## Key features

- **Foldable ready**: tested on iPhone Duo. See [Foldables, tablets and split screen](#foldables-tablets-and-split-screen).
- **Connect**: `initialize()` with the camera URL.
- **Capture**: `capturePicture()` takes a photo.
- **Live preview**: `livePreview()` and `stopLivePreview()`, plus GPU-to-Canvas Mode A streaming via `Ricoh360PreviewSurface` (`@capgo/capacitor-native-surface`).
- **Files**: `listFiles()` and `getCameraAsset()` read media stored on the camera.
- **Settings and commands**: `readSettings()`, `setSettings()` and `sendCommand()` for raw camera API calls.
- **Platforms**: iOS and Android. Not available on web.

## Documentation

The most complete doc is available here: https://capgo.app/docs/plugins/ricoh360-camera-plugin/

## Compatibility

| Plugin version | Capacitor compatibility | Maintained |
| -------------- | ----------------------- | ---------- |
| v9.\*.\* | v9.\*.\* | ✅ |
| v8.\*.\* | v8.\*.\* | On demand |
| v7.\*.\*       | v7.\*.\*                | On demand   |
| v6.\*.\*       | v6.\*.\*                | ❌          |
| v5.\*.\*       | v5.\*.\*                | ❌          |

> **Note:** The major version of this plugin follows the major version of Capacitor. Use the version that matches your Capacitor installation (e.g., plugin v9 for Capacitor 9). Only the latest major version is actively maintained.

## Migrating from v8 to v9

v9 of `@capgo/capacitor-ricoh360` targets Capacitor 9. Update Capacitor and this plugin together, then sync the native projects:

```bash
npm install @capacitor/core@^9.0.0 @capacitor/cli@^9.0.0 @capacitor/ios@^9.0.0 @capacitor/android@^9.0.0 @capgo/capacitor-ricoh360@^9.0.0
npx cap sync
```

Capacitor 9 needs Node.js 24+, iOS 16+ (Xcode 27) and Android minSdk 26 / compileSdk 37. Follow the official [Capacitor 9 update guide](https://capacitorjs.com/docs/updating/9-0) for the app side changes.

No plugin API was removed: the JavaScript API of v9 is the same as v8.

## Foldables, tablets and split screen

The live preview re-lays out when the device folds or unfolds.

- **iPhone Duo**: tested on the iPhone Duo simulator (iOS 27.2) on the folded cover screen, the unfolded inner screen, and through a live fold and unfold.
- **Android foldables (Galaxy Z Fold, Pixel Fold), tablets and multi-window**: the preview follows the window size when the host activity handles `orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|screenLayout|navigation|density` in `android:configChanges` (the fold-related entries of the current Capacitor app template, which also lists `locale|uiMode`; only add `uiMode` if your app handles theme changes itself, and check projects created from older templates for missing entries). If your activity is recreated instead, the plugin stops the stream and closes its camera connection. After the recreation, call `initialize` again with your camera URL (the new plugin instance starts with the default `http://192.168.1.1`), then call `livePreview`.

## Install

You can use our AI-Assisted Setup to install the plugin. Add the Capgo skills to your AI tool using the following command:

```bash
npx skills add https://github.com/cap-go/capacitor-skills --skill capacitor-plugins
```

Then use the following prompt:

```text
Use the `capacitor-plugins` skill from `cap-go/capacitor-skills` to install the `@capgo/capacitor-ricoh360` plugin in my project.
```

```bash
bun add @capgo/capacitor-ricoh360
bunx cap sync
```

## GPU-to-Canvas Live Preview (`Ricoh360PreviewSurface`)

Turn it on in your Capacitor config, then sync. With Swift Package Manager and Gradle there is nothing else to install or edit: the sync hook adds the native code. CocoaPods needs one extra step, below. Apps using only the standard camera API leave it off and ship no extra code.

```ts
import type { CapacitorConfig } from '@capacitor/cli';
import type { Ricoh360CameraConfig } from '@capgo/capacitor-ricoh360';

const config: CapacitorConfig = {
  plugins: {
    Ricoh360Camera: {
      nativeSurface: true,
    } satisfies Ricoh360CameraConfig,
  },
};

export default config;
```

```sh
npx cap sync
```

- **CocoaPods**: the sync hook only configures Swift Package Manager and Gradle. Install Native Surface in the app, then select this plugin's `NativeSurface` subspec in your app target in `ios/App/Podfile`, next to the generated pods, and sync again:

  ```sh
  npm install @capgo/capacitor-native-surface@^9.1.0
  ```

  ```ruby
  pod 'CapgoCapacitorRicoh360/NativeSurface', :path => '../../node_modules/@capgo/capacitor-ricoh360'
  ```

- **Swift Package Manager** with this option on needs `@capacitor/cli` 9.1.1 or later.
- **Upgrading**: Native Surface is now off until you set `nativeSurface: true`. If your app installed `@capgo/capacitor-native-surface` directly, set the option, and remove that dependency or upgrade it to `^9.1.0` (older versions lack the API this plugin calls).

For script tags, load the native-surface bundle before starting a canvas preview. Worker mode is opt-in. With `useWorker: true`, use a fresh canvas for each session because transferring a canvas is irreversible.

In direct `url` mode, use `Ricoh360PreviewSurface` (powered by `@capgo/capacitor-native-surface`, Mode A `ricoh360-preview` producer) to render decoded Ricoh Theta MJPEG live preview frames directly into a standard DOM `<canvas>` without making the WebView transparent. This enables CSS clipping, modals/overlays on top of the preview, and WebGL 360° projection in the DOM.

```ts
import { Ricoh360PreviewSurface } from '@capgo/capacitor-ricoh360';

const canvas = document.querySelector<HTMLCanvasElement>('#ricoh-canvas')!;
const surface = new Ricoh360PreviewSurface(canvas, {
  // Optional: connect directly to a Ricoh Theta camera or MJPEG stream URL.
  // Without url, start Ricoh360Camera.livePreview with displayInFront: false.
  url: 'http://192.168.1.1',
  width: 1024,
  height: 512,
  fps: 30,
});

await surface.start();
// Later:
await surface.stop();
```

Without `url`, start `Ricoh360Camera.livePreview()` with `displayInFront: false`. This mode shares its frames and keeps the legacy native view behind the canvas. Only direct mode avoids the legacy WebView transparency setup.

For direct streams, `await surface.setUrl(url)` returns `{ connected: true }` when native startup is accepted. An invalid URL returns `{ connected: false }` and leaves the current stream unchanged. Before startup a valid URL is saved for later and returns `{ connected: false }`. Use `await surface.getStatus()` for the camera stream state (`idle`, `connecting`, `streaming`, or `error`) and optional error message. `onError` covers surface transport and decoder errors.

On iOS, specifying only one dimension preserves the source aspect ratio with even pixel sizes. Enabling `autoResize` updates both dimensions on canvas resize. Android keeps the encoder size fixed for the session.

## API

<docgen-index>

* [`initialize(...)`](#initialize)
* [`getCameraAsset(...)`](#getcameraasset)
* [`listFiles(...)`](#listfiles)
* [`capturePicture()`](#capturepicture)
* [`captureVideo(...)`](#capturevideo)
* [`livePreview(...)`](#livepreview)
* [`stopLivePreview()`](#stoplivepreview)
* [`readSettings(...)`](#readsettings)
* [`setSettings(...)`](#setsettings)
* [`sendCommand(...)`](#sendcommand)
* [`getPluginVersion()`](#getpluginversion)
* [Interfaces](#interfaces)
* [Type Aliases](#type-aliases)

</docgen-index>

<docgen-api>
<!--Update the source file JSDoc comments and rerun docgen to update the docs below-->

### initialize(...)

```typescript
initialize(options: InitializeOptions) => Promise<CommandResponse>
```

Initializes the SDK with camera URL

| Param         | Type                                                            |
| ------------- | --------------------------------------------------------------- |
| **`options`** | <code><a href="#initializeoptions">InitializeOptions</a></code> |

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### getCameraAsset(...)

```typescript
getCameraAsset(options: GetCameraAssetOptions) => Promise<GetCameraAssetResponse>
```

Retrieves a camera asset from a URL and returns it as base64

| Param         | Type                                                                    | Description                                       |
| ------------- | ----------------------------------------------------------------------- | ------------------------------------------------- |
| **`options`** | <code><a href="#getcameraassetoptions">GetCameraAssetOptions</a></code> | Object containing the URL to fetch the asset from |

**Returns:** <code>Promise&lt;<a href="#getcameraassetresponse">GetCameraAssetResponse</a>&gt;</code>

--------------------


### listFiles(...)

```typescript
listFiles(options?: ListFilesOptions | undefined) => Promise<ListFilesResponse>
```

Lists files stored on the camera

| Param         | Type                                                          | Description                                        |
| ------------- | ------------------------------------------------------------- | -------------------------------------------------- |
| **`options`** | <code><a href="#listfilesoptions">ListFilesOptions</a></code> | Optional parameters to filter and paginate results |

**Returns:** <code>Promise&lt;<a href="#listfilesresponse">ListFilesResponse</a>&gt;</code>

--------------------


### capturePicture()

```typescript
capturePicture() => Promise<CommandResponse>
```

Captures a picture

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### captureVideo(...)

```typescript
captureVideo(options: VideoCaptureOptions) => Promise<CommandResponse>
```

Captures a video

| Param         | Type                                                                |
| ------------- | ------------------------------------------------------------------- |
| **`options`** | <code><a href="#videocaptureoptions">VideoCaptureOptions</a></code> |

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### livePreview(...)

```typescript
livePreview(options: LivePreviewOptions) => Promise<CommandResponse>
```

Starts live preview

| Param         | Type                                                              |
| ------------- | ----------------------------------------------------------------- |
| **`options`** | <code><a href="#livepreviewoptions">LivePreviewOptions</a></code> |

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### stopLivePreview()

```typescript
stopLivePreview() => Promise<CommandResponse>
```

Stops live preview

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### readSettings(...)

```typescript
readSettings(options: { options: string[]; }) => Promise<CommandResponse>
```

Reads camera settings

| Param         | Type                                | Description                               |
| ------------- | ----------------------------------- | ----------------------------------------- |
| **`options`** | <code>{ options: string[]; }</code> | Array of option names to read from camera |

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### setSettings(...)

```typescript
setSettings(options: { options: Record<string, any>; }) => Promise<CommandResponse>
```

Sets camera settings

| Param         | Type                                                                       | Description                              |
| ------------- | -------------------------------------------------------------------------- | ---------------------------------------- |
| **`options`** | <code>{ options: <a href="#record">Record</a>&lt;string, any&gt;; }</code> | Object containing camera settings to set |

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### sendCommand(...)

```typescript
sendCommand(options: { endpoint: string; payload: Record<string, any>; }) => Promise<CommandResponse>
```

Send raw command to camera

| Param         | Type                                                                                         |
| ------------- | -------------------------------------------------------------------------------------------- |
| **`options`** | <code>{ endpoint: string; payload: <a href="#record">Record</a>&lt;string, any&gt;; }</code> |

**Returns:** <code>Promise&lt;<a href="#commandresponse">CommandResponse</a>&gt;</code>

--------------------


### getPluginVersion()

```typescript
getPluginVersion() => Promise<{ version: string; }>
```

Get the native Capacitor plugin version

**Returns:** <code>Promise&lt;{ version: string; }&gt;</code>

--------------------


### Interfaces


#### CommandResponse

| Prop           | Type                |
| -------------- | ------------------- |
| **`session`**  | <code>string</code> |
| **`info`**     | <code>string</code> |
| **`preview`**  | <code>string</code> |
| **`picture`**  | <code>string</code> |
| **`settings`** | <code>string</code> |


#### InitializeOptions

| Prop      | Type                |
| --------- | ------------------- |
| **`url`** | <code>string</code> |


#### GetCameraAssetResponse

| Prop             | Type                |
| ---------------- | ------------------- |
| **`statusCode`** | <code>number</code> |
| **`data`**       | <code>string</code> |
| **`filePath`**   | <code>string</code> |


#### GetCameraAssetOptions

| Prop             | Type                 |
| ---------------- | -------------------- |
| **`url`**        | <code>string</code>  |
| **`saveToFile`** | <code>boolean</code> |


#### ListFilesResponse

| Prop          | Type                                                                                                                                                                                                                                                  |
| ------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **`results`** | <code>{ entries: { name: string; fileUrl: string; size: number; dateTimeZone: string; width?: number; height?: number; previewUrl?: string; _projectionType?: string; isProcessed?: boolean; _thumbSize?: number; }[]; totalEntries: number; }</code> |


#### ListFilesOptions

| Prop                | Type                                     |
| ------------------- | ---------------------------------------- |
| **`fileType`**      | <code>'all' \| 'image' \| 'video'</code> |
| **`startPosition`** | <code>number</code>                      |
| **`entryCount`**    | <code>number</code>                      |
| **`maxThumbSize`**  | <code>number</code>                      |
| **`_detail`**       | <code>boolean</code>                     |


#### VideoCaptureOptions

| Prop             | Type                      |
| ---------------- | ------------------------- |
| **`resolution`** | <code>'4K' \| '2K'</code> |
| **`frameRate`**  | <code>number</code>       |
| **`bitrate`**    | <code>number</code>       |


#### LivePreviewOptions

| Prop                 | Type                 |
| -------------------- | -------------------- |
| **`displayInFront`** | <code>boolean</code> |
| **`cropPreview`**    | <code>boolean</code> |


### Type Aliases


#### Record

Construct a type with a set of properties K of type T

<code>{ [P in K]: T; }</code>

</docgen-api>
