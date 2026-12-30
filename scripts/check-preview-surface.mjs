// Run after bun run build to exercise the published bundles without a browser.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';

const require = createRequire(import.meta.url);
assert.ok(require('../dist/plugin.cjs.js').Ricoh360Camera);
const context = { URL, capacitorExports: { registerPlugin: (name) => ({ name }), WebPlugin: class {} } };
runInNewContext(readFileSync(new URL('../dist/plugin.js', import.meta.url), 'utf8'), context);
const { Ricoh360Camera, Ricoh360PreviewSurface } = context.capacitorRicoh360Camera;
assert.ok(Ricoh360Camera);

const events = [];
let startupOptions;
let release;
const pending = new Promise((resolve) => {
  release = resolve;
});
let fail = false;
context.capacitorNativeSurface = {
  NativeSurfaceClient: class {
    constructor(canvas, options) {
      startupOptions = options.options;
      assert.equal(options.useWorker, false);
      assert.equal(options.options.sourceWidth, 'false');
      assert.equal(options.options.sourceHeight, 'true');
    }
    async start() {
      events.push('starting');
      await pending;
      if (fail) throw new Error('startup failed');
      events.push('started');
    }
    async stop() {
      events.push('stop');
      if (fail) throw new Error('cleanup failed');
    }
    requestKeyFrame() {
      events.push('keyframe');
    }
    async sendCommand(command, payload) {
      if (command === 'setUrl') return { result: { connected: payload.url === 'http://camera' } };
      if (command === 'getStatus') return { result: { state: 'error', error: 'HTTP 403' } };
      events.push(command);
    }
  },
};

const surface = new Ricoh360PreviewSurface({}, { width: 1024 });
const start = surface.start();
const stop = surface.stop();
await new Promise((resolve) => setImmediate(resolve));
assert.deepEqual(events, ['starting']);
release();
await Promise.all([start, stop]);
assert.deepEqual(events, ['starting', 'started', 'stop']);
assert.equal(surface.isRunning, false);

fail = true;
await assert.rejects(surface.start(), /startup failed/);
assert.deepEqual(events.slice(-2), ['starting', 'stop']);
assert.equal(surface.isRunning, false);
fail = false;
await surface.start();
await surface.refresh();
await surface.stop();
assert.deepEqual(events.slice(-5), ['starting', 'started', 'keyframe', 'refresh', 'stop']);

assert.equal((await surface.getStatus()).state, 'idle');
assert.equal((await surface.setUrl('http://saved')).connected, false);
assert.equal(surface.url, 'http://saved');
await surface.start();
assert.equal((await surface.setUrl('http://camera')).connected, true);
for (const url of ['', '/relative', 'file:///local', 'http://', 'http://rejected']) {
  assert.equal((await surface.setUrl(url)).connected, false);
  assert.equal(surface.url, 'http://camera');
}
const status = await surface.getStatus();
assert.equal(status.state, 'error');
assert.equal(status.error, 'HTTP 403');
await surface.disconnectStream();
assert.equal(surface.url, undefined);
assert.equal(events.at(-1), 'disconnect');
await surface.stop();

await surface.start();
const change = surface.setUrl('http://camera', 'GET');
const disconnect = surface.disconnectStream();
const [reply] = await Promise.all([change, disconnect]);
assert.equal(reply.connected, true);
assert.equal(surface.url, undefined);
await surface.stop();
await surface.start();
assert.equal(startupOptions.url, undefined);
assert.equal(startupOptions.method, undefined);
await surface.stop();
