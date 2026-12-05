// SPDX-License-Identifier: GPL-3.0-or-later
// Octo's host bridge for the sandbox document. New file, not derived from
// vega-app: it replaces vega-app's window.ReactNativeWebView.postMessage.
//
// The document runs in a webview_flutter WebView. The Dart side
// (lib/watch/sandbox/sandbox_host.dart) registers a JavaScript channel:
//
//   controller.addJavaScriptChannel('octoSandbox', onMessageReceived: ...)
//
// which exposes window.octoSandbox.postMessage(message). The channel only
// carries strings, so every frame is sent as one JSON string.
//
// The channel is registered before the HTML is loaded, so it normally exists
// when this script runs. If it does not yet, the bridge polls every 20 ms for
// up to 10 s and keeps up to 256 frames in a queue, flushed in order once the
// channel appears. If it never appears the queue is dropped and the host's
// own ready timeout reports the failure.
//
// Host to sandbox is unchanged from vega-app: the host calls
// window.__sandboxReceive(encoded) (see sandboxDocument.ts).

const CHANNEL_NAME = 'octoSandbox';
const POLL_INTERVAL_MS = 20;
const POLL_LIMIT_MS = 10_000;
const MAX_PENDING = 256;

interface JavaScriptChannel {
  postMessage?: (message: string) => void;
}

const getChannel = (): JavaScriptChannel | undefined =>
  (window as unknown as Record<string, JavaScriptChannel | undefined>)[
    CHANNEL_NAME
  ];

const isChannelReady = (): boolean =>
  typeof getChannel()?.postMessage === 'function';

let ready = false;
let gaveUp = false;
const pending: string[] = [];
const readyCallbacks: Array<() => void> = [];

const deliver = (json: string): void => {
  try {
    getChannel()?.postMessage?.(json);
  } catch {
    // The channel is the only way out; nothing else to do.
  }
};

const markReady = (): void => {
  if (ready) {
    return;
  }
  ready = true;
  const queued = pending.splice(0, pending.length);
  for (const json of queued) {
    deliver(json);
  }
  const callbacks = readyCallbacks.splice(0, readyCallbacks.length);
  for (const callback of callbacks) {
    callback();
  }
};

/** Sends one serialized frame to the Dart host. */
export const postToHost = (json: string): void => {
  if (ready) {
    deliver(json);
    return;
  }
  if (!gaveUp && pending.length < MAX_PENDING) {
    pending.push(json);
  }
};

/** Runs [callback] once the host channel can deliver frames. */
export const whenHostReady = (callback: () => void): void => {
  if (ready) {
    callback();
    return;
  }
  if (!gaveUp) {
    readyCallbacks.push(callback);
  }
};

if (isChannelReady()) {
  markReady();
} else {
  const startedAt = Date.now();
  const timer = setInterval(() => {
    if (isChannelReady()) {
      clearInterval(timer);
      markReady();
    } else if (Date.now() - startedAt >= POLL_LIMIT_MS) {
      clearInterval(timer);
      gaveUp = true;
      pending.length = 0;
      readyCallbacks.length = 0;
    }
  }, POLL_INTERVAL_MS);
}
