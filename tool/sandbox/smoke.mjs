// SPDX-License-Identifier: GPL-3.0-or-later
//
// Node smoke test for assets/sandbox/runtime.js. It does not replace a test
// on an Android WebView, but it runs the real bundle end to end:
//  - the document runs in a vm context that mimics the WebView window and
//    webview_flutter's JavaScript channel (window.octoSandbox.postMessage)
//  - each `new Worker(blobUrl)` becomes a node:worker_threads Worker, so
//    terminate() really stops runaway provider code
//  - host frames are encoded exactly as SandboxHost.encodeHostFrame in
//    lib/watch/sandbox/sandbox_host.dart does: base64(utf8(json)) inside a
//    JSON string literal with U+2028 and U+2029 escaped
//  - the Content-Security-Policy SandboxHost puts on the document is NOT
//    applied here; only a device run checks it
//
// Usage (from tool/sandbox): npm run smoke
import {readFileSync, existsSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {fileURLToPath} from 'node:url';
import vm from 'node:vm';
import {Worker as NodeWorker} from 'node:worker_threads';
import assert from 'node:assert/strict';

const toolDir = dirname(fileURLToPath(import.meta.url));
const projectRoot = join(toolDir, '..', '..');
const runtime = readFileSync(join(projectRoot, 'assets', 'sandbox', 'runtime.js'), 'utf8');
const iaDir = join(projectRoot, '.reference', 'vega-providers', 'dist', 'internetArchive');

const WORKER_BOOTSTRAP = `
const {parentPort} = require('node:worker_threads');
let listener = null;
const queue = [];
globalThis.self = globalThis;
globalThis.postMessage = message => parentPort.postMessage(message);
globalThis.addEventListener = (type, fn) => {
  if (type !== 'message') return;
  listener = fn;
  for (const data of queue.splice(0)) fn({data});
};
let booted = false;
parentPort.on('message', data => {
  if (!booted) {
    booted = true;
    (0, eval)(data.source);
    return;
  }
  if (listener) listener({data}); else queue.push(data);
});
`;

/** Encodes a host frame the way the Dart SandboxHost does. */
const encodeFrame = frame => {
  const b64 = Buffer.from(JSON.stringify(frame), 'utf8').toString('base64');
  return JSON.stringify(b64).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
};

const createSandbox = ({bridgeAtLoad}) => {
  const frames = [];
  const waiters = [];
  const workers = new Set();
  const blobs = new Map();
  let nextBlob = 0;

  const onFrame = json => {
    const frame = JSON.parse(json);
    frames.push(frame);
    for (const waiter of [...waiters]) {
      if (waiter.match(frame)) {
        waiters.splice(waiters.indexOf(waiter), 1);
        waiter.resolve(frame);
      }
    }
  };

  const channel = {
    postMessage: json => {
      assert.equal(typeof json, 'string');
      onFrame(json);
    },
  };

  class ShimWorker {
    constructor(url) {
      const blob = blobs.get(url);
      assert.ok(blob, 'worker url must come from createObjectURL');
      this.onmessage = null;
      this.onerror = null;
      this.pending = [];
      this.started = false;
      this.thread = new NodeWorker(WORKER_BOOTSTRAP, {eval: true});
      this.thread.on('message', data => this.onmessage?.({data}));
      this.thread.on('error', error => this.onerror?.({message: error.message}));
      this.thread.unref();
      workers.add(this);
      blob.text().then(source => {
        this.thread.postMessage({source});
        this.started = true;
        for (const message of this.pending.splice(0)) this.thread.postMessage(message);
      });
    }
    postMessage(message) {
      if (this.started) this.thread.postMessage(message);
      else this.pending.push(message);
    }
    terminate() {
      workers.delete(this);
      this.thread.terminate();
    }
  }

  const target = new EventTarget();
  const context = vm.createContext({
    Blob,
    TextEncoder,
    TextDecoder,
    JSON,
    setTimeout,
    clearTimeout,
    setInterval,
    clearInterval,
    console,
    Event,
    Worker: ShimWorker,
    URL: {
      createObjectURL: blob => {
        const url = `blob:https://provider-sandbox.invalid/${++nextBlob}`;
        blobs.set(url, blob);
        return url;
      },
    },
    addEventListener: (...args) => target.addEventListener(...args),
    removeEventListener: (...args) => target.removeEventListener(...args),
    dispatchEvent: event => target.dispatchEvent(event),
  });
  context.window = context;
  if (bridgeAtLoad) {
    context.octoSandbox = channel;
  }

  vm.runInContext(runtime, context, {filename: 'runtime.js'});

  return {
    frames,
    workers,
    attachChannel() {
      context.octoSandbox = channel;
    },
    send(frame) {
      vm.runInContext(`window.__sandboxReceive(${encodeFrame(frame)});true;`, context);
    },
    sendRaw(script) {
      vm.runInContext(script, context);
    },
    next(match, timeoutMs = 10_000) {
      const found = frames.find(match);
      if (found) {
        frames.splice(frames.indexOf(found), 1);
        return Promise.resolve(found);
      }
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('timed out waiting for frame')), timeoutMs);
        waiters.push({
          match,
          resolve: frame => {
            clearTimeout(timer);
            frames.splice(frames.indexOf(frame), 1);
            resolve(frame);
          },
        });
      });
    },
    dispose() {
      for (const worker of workers) worker.terminate();
    },
  };
};

const tests = [];
const test = (name, fn) => tests.push({name, fn});

test('ready waits until the octoSandbox channel exists (polling)', async () => {
  const sandbox = createSandbox({bridgeAtLoad: false});
  await new Promise(resolve => setTimeout(resolve, 100));
  assert.equal(sandbox.frames.length, 0, 'no frame before the channel exists');
  sandbox.attachChannel();
  await sandbox.next(f => f.type === 'ready', 1000);
  sandbox.dispose();
});

test('ready is immediate when the channel already exists', async () => {
  const sandbox = createSandbox({bridgeAtLoad: true});
  assert.deepEqual(sandbox.frames, [{type: 'ready'}], 'ready is sent synchronously');
  const frame = await sandbox.next(f => f.type === 'ready', 1000);
  assert.deepEqual(frame, {type: 'ready'});
  sandbox.dispose();
});

test('frames posted before the channel exists are queued and flushed in order', async () => {
  const sandbox = createSandbox({bridgeAtLoad: false});
  sandbox.sendRaw('window.__sandboxReceive("not base64 json");true;');
  await new Promise(resolve => setTimeout(resolve, 60));
  assert.equal(sandbox.frames.length, 0);
  sandbox.attachChannel();
  await sandbox.next(f => f.type === 'ready', 1000);
  assert.equal(sandbox.frames[0]?.type, 'log', 'the queued log frame is flushed first');
  assert.equal(sandbox.frames.length, 1);
  sandbox.dispose();
});

const withSandbox = async fn => {
  const sandbox = createSandbox({bridgeAtLoad: true});
  await sandbox.next(f => f.type === 'ready');
  try {
    await fn(sandbox);
  } finally {
    sandbox.dispose();
  }
};

test('invoke resolves module exports, keeps state and strips functions', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't1',
      moduleCode:
        'providerGlobal.count = (providerGlobal.count || 0) + 1;' +
        'exports.catalog = [{title: "A \\u2028 B", filter: "a"}];' +
        'exports.genres = async () => [{title: "G", filter: "g"}];' +
        'exports.fn = function () { throw new Error("x"); };',
      args: {commonHeaders: {'User-Agent': 'UA'}},
      state: {count: 41},
      timeoutMs: 5000,
    });
    const result = await sandbox.next(f => f.type === 'result' && f.token === 't1');
    assert.equal(result.error, undefined);
    assert.deepEqual(result.result.catalog, [{title: 'A \u2028 B', filter: 'a'}]);
    assert.deepEqual(result.result.genres, [{title: 'G', filter: 'g'}]);
    assert.equal('fn' in result.result, false, 'functions are dropped by the JSON round trip');
    assert.deepEqual(result.state, {count: 42});
  });
});

test('axios and fetch go through the rpc channel with commonHeaders', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't2',
      exportName: 'getPosts',
      moduleCode: `exports.getPosts = async function ({filter, providerContext}) {
        const res = await providerContext.axios.get('https://example.com/list?q=' + filter, {headers: providerContext.commonHeaders});
        const $ = providerContext.cheerio.load(res.data);
        const html = providerContext.cheerio.load('<div><!-- note --><p>x</p></div>')('div').html();
        const f = await fetch('https://example.com/raw', {method: 'POST', body: 'a=1'});
        return [{title: $('h1').text(), link: res.headers['x-set-cookie'] || '', image: html, raw: await f.text(), status: f.status}];
      };`,
      args: {filter: 'abc', page: 1, providerValue: 'demo', commonHeaders: {'User-Agent': 'UA-1'}},
      state: {},
      timeoutMs: 5000,
    });
    const rpc1 = await sandbox.next(f => f.type === 'rpc' && f.token === 't2');
    assert.equal(rpc1.operation, 'fetch');
    assert.equal(rpc1.args.url, 'https://example.com/list?q=abc');
    assert.ok(rpc1.args.init.headers.some(([k, v]) => k.toLowerCase() === 'user-agent' && v === 'UA-1'));
    sandbox.send({
      type: 'rpc-result',
      token: 't2',
      id: rpc1.id,
      result: {
        status: 200,
        statusText: 'OK',
        url: 'https://example.com/list?q=abc',
        headers: [['content-type', 'text/html'], ['set-cookie', 'a=1'], ['x-set-cookie', 'a=1']],
        bodyBase64: Buffer.from('<h1>Hello \u2029 world</h1>').toString('base64'),
      },
    });
    const rpc2 = await sandbox.next(f => f.type === 'rpc' && f.token === 't2');
    assert.equal(rpc2.args.url, 'https://example.com/raw');
    assert.equal(rpc2.args.init.method, 'POST');
    assert.deepEqual(rpc2.args.init.body, {kind: 'text', value: 'a=1'});
    sandbox.send({
      type: 'rpc-result',
      token: 't2',
      id: rpc2.id,
      result: {status: 201, statusText: 'Created', url: 'https://example.com/raw', headers: [], bodyBase64: Buffer.from('raw-body').toString('base64')},
    });
    const result = await sandbox.next(f => f.type === 'result' && f.token === 't2');
    assert.equal(result.error, undefined, result.error);
    assert.deepEqual(result.result, [
      {title: 'Hello \u2029 world', link: 'a=1', image: '<!-- note --><p>x</p>', raw: 'raw-body', status: 201},
    ]);
  });
});

test('rpc errors reject inside the provider', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't3',
      exportName: 'getMeta',
      moduleCode: `exports.getMeta = async ({providerContext}) => {
        try { await providerContext.openWebView('https://example.com', {waitForCookie: 'cf'}); }
        catch (e) { return {title: 'caught', message: e.message}; }
      };`,
      args: {},
      state: {},
      timeoutMs: 5000,
    });
    const rpc = await sandbox.next(f => f.type === 'rpc' && f.token === 't3');
    assert.equal(rpc.operation, 'openWebView');
    assert.deepEqual(rpc.args, {url: 'https://example.com', options: {waitForCookie: 'cf'}});
    sandbox.send({type: 'rpc-result', token: 't3', id: rpc.id, error: 'waf_not_supported'});
    const result = await sandbox.next(f => f.type === 'result' && f.token === 't3');
    assert.deepEqual(result.result, {title: 'caught', message: 'waf_not_supported'});
  });
});

test('ambient network capabilities are removed in the worker', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't4',
      exportName: 'probe',
      moduleCode: `exports.probe = async () => ({
        fetchIsShim: typeof fetch === 'function',
        globalFetch: typeof globalThis,
        xhr: typeof XMLHttpRequest,
        ws: typeof WebSocket,
        importScripts: typeof importScripts,
        requireResult: JSON.stringify(require('fs')),
      });`,
      args: {},
      state: {},
      timeoutMs: 5000,
    });
    const result = await sandbox.next(f => f.type === 'result' && f.token === 't4');
    assert.deepEqual(result.result, {
      fetchIsShim: true,
      globalFetch: 'undefined',
      xhr: 'undefined',
      ws: 'undefined',
      importScripts: 'undefined',
      requireResult: '{}',
    });
  });
});

test('runaway provider code is terminated by the document timeout', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't5',
      exportName: 'spin',
      moduleCode: 'exports.spin = () => { while (true) {} };',
      args: {},
      state: {},
      timeoutMs: 300,
    });
    const result = await sandbox.next(f => f.type === 'result' && f.token === 't5');
    assert.equal(result.error, 'Provider execution timed out');
  });
});

test('cancel terminates the worker without a result', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't6',
      exportName: 'wait',
      moduleCode: 'exports.wait = () => new Promise(() => {});',
      args: {},
      state: {},
      timeoutMs: 5000,
    });
    await new Promise(resolve => setTimeout(resolve, 100));
    const before = sandbox.workers.size;
    sandbox.send({type: 'cancel', token: 't6'});
    assert.equal(sandbox.workers.size, before - 1);
    await new Promise(resolve => setTimeout(resolve, 200));
    assert.equal(sandbox.frames.filter(f => f.token === 't6').length, 0);
  });
});

test('provider errors and malformed frames are reported', async () => {
  await withSandbox(async sandbox => {
    sandbox.send({
      type: 'invoke',
      token: 't7',
      exportName: 'missing',
      moduleCode: 'exports.other = 1;',
      args: {},
      state: {},
      timeoutMs: 5000,
    });
    const result = await sandbox.next(f => f.type === 'result' && f.token === 't7');
    assert.equal(result.error, 'Provider module does not export missing');
    sandbox.sendRaw('window.__sandboxReceive("not base64 json");true;');
    const log = await sandbox.next(f => f.type === 'log');
    assert.equal(log.level, 'error');
    assert.match(log.message, /^Malformed host frame/);
  });
});

if (existsSync(join(iaDir, 'catalog.js'))) {
  test('internetArchive catalog.js and posts.js run unchanged', async () => {
    await withSandbox(async sandbox => {
      sandbox.send({
        type: 'invoke',
        token: 'ia1',
        moduleCode: readFileSync(join(iaDir, 'catalog.js'), 'utf8'),
        args: {commonHeaders: {}},
        state: {},
        timeoutMs: 5000,
      });
      const catalog = await sandbox.next(f => f.type === 'result' && f.token === 'ia1');
      assert.ok(Array.isArray(catalog.result.catalog) && catalog.result.catalog.length > 0);
      assert.ok(Array.isArray(catalog.result.genres) && catalog.result.genres.length > 0);

      sandbox.send({
        type: 'invoke',
        token: 'ia2',
        exportName: 'getPosts',
        moduleCode: readFileSync(join(iaDir, 'posts.js'), 'utf8'),
        args: {filter: catalog.result.catalog[0].filter, page: 1, providerValue: 'internetArchive', commonHeaders: {'User-Agent': 'UA'}},
        state: {},
        timeoutMs: 5000,
      });
      // posts.js reads its settings from kvStore before searching.
      for (;;) {
        const rpc = await sandbox.next(f => f.type === 'rpc' && f.token === 'ia2');
        if (rpc.operation === 'kvGet') {
          sandbox.send({type: 'rpc-result', token: 'ia2', id: rpc.id});
          continue;
        }
        assert.equal(rpc.operation, 'fetch');
        assert.match(rpc.args.url, /^https:\/\/archive\.org\/advancedsearch\.php\?/);
        const body = JSON.stringify({response: {docs: [{identifier: 'night_of_the_living_dead', title: 'Night of the Living Dead', year: '1968'}]}});
        sandbox.send({
          type: 'rpc-result',
          token: 'ia2',
          id: rpc.id,
          result: {status: 200, statusText: 'OK', url: rpc.args.url, headers: [['content-type', 'application/json']], bodyBase64: Buffer.from(body).toString('base64')},
        });
        break;
      }
      const posts = await sandbox.next(f => f.type === 'result' && f.token === 'ia2');
      assert.equal(posts.error, undefined, posts.error);
      assert.deepEqual(posts.result, [
        {
          title: 'Night of the Living Dead',
          link: 'night_of_the_living_dead',
          image: 'https://archive.org/services/img/night_of_the_living_dead',
          cornerTag: '1968',
        },
      ]);
    });
  });
}

let failed = 0;
for (const {name, fn} of tests) {
  try {
    await fn();
    console.log(`ok   ${name}`);
  } catch (error) {
    failed++;
    console.log(`FAIL ${name}\n     ${error?.stack ?? error}`);
  }
}
console.log(`${tests.length - failed}/${tests.length} passed`);
process.exit(failed ? 1 : 0);
