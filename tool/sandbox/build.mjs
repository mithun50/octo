// @ts-check
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Builds assets/sandbox/runtime.js, the provider sandbox runtime that
// lib/watch/sandbox/sandbox_host.dart inlines into its sandbox WebView.
//
// The two esbuild passes reproduce vega-app@9ccc0c8
// scripts/build-sandbox-runtime.mjs (Apache-2.0):
//  1. bundle the worker (provider execution realm, includes axios + cheerio)
//     as an es2020 IIFE
//  2. bundle the document (worker supervisor), inlining pass 1 as
//     `__WORKER_SOURCE__`
// vega-app wraps the result in a generated .ts module; Octo writes plain JS.
//
// Usage (from tool/sandbox): npm install && npm run build
import {build, transform} from 'esbuild';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {dirname, join, relative, sep} from 'node:path';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';

const toolDir = dirname(fileURLToPath(import.meta.url));
const projectRoot = join(toolDir, '..', '..');
const srcDir = join(toolDir, 'src');
const outFile = join(projectRoot, 'assets', 'sandbox', 'runtime.js');
const noticesFile = join(
  projectRoot,
  'assets',
  'sandbox',
  'THIRD_PARTY_NOTICES.txt',
);

const shared = {
  bundle: true,
  format: /** @type {const} */ ('iife'),
  platform: /** @type {const} */ ('browser'),
  target: 'es2020',
  minify: true,
  write: false,
  legalComments: /** @type {const} */ ('none'),
  logLevel: /** @type {const} */ ('warning'),
  metafile: true,
};

/** @type {Set<string>} */
const bundledInputs = new Set();

const bundleFile = async (entry, define = {}) => {
  const result = await build({...shared, entryPoints: [entry], define});
  const output = result.outputFiles?.[0];
  if (!output) {
    throw new Error(`esbuild produced no output for ${entry}`);
  }
  for (const input of Object.keys(result.metafile?.inputs ?? {})) {
    bundledInputs.add(input);
  }
  return output.text;
};

/** Package roots (relative to tool/sandbox) of every bundled node module. */
const bundledPackages = () => {
  const roots = new Set();
  for (const input of bundledInputs) {
    const parts = input.split(/[\\/]/);
    const index = parts.lastIndexOf('node_modules');
    if (index < 0) {
      continue;
    }
    const nameParts = parts[index + 1]?.startsWith('@')
      ? parts.slice(index + 1, index + 3)
      : parts.slice(index + 1, index + 2);
    roots.add(parts.slice(0, index + 1).concat(nameParts).join('/'));
  }
  return [...roots].sort();
};

const LICENSE_FILES = [
  'LICENSE',
  'LICENSE.md',
  'LICENSE.txt',
  'license',
  'license.md',
  'LICENCE',
  'LICENCE.md',
];

const writeNotices = () => {
  const sections = [];
  for (const root of bundledPackages()) {
    const dir = join(toolDir, root);
    const pkg = JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'));
    const licenseName = LICENSE_FILES.find(name => existsSync(join(dir, name)));
    const licenseText = licenseName
      ? readFileSync(join(dir, licenseName), 'utf8').trim()
      : `License: ${pkg.license ?? 'unknown'} (no license file in the package)`;
    sections.push(
      `${pkg.name} ${pkg.version} (${pkg.license ?? 'unknown'})\n` +
        `${'-'.repeat(60)}\n${licenseText}\n`,
    );
  }
  const vegaLicense = readFileSync(join(toolDir, 'LICENSE-vega-app.txt'), 'utf8')
    .replace(/\r\n/g, '\n')
    .trim();
  const text =
    'Third-party notices for assets/sandbox/runtime.js\n' +
    `${'='.repeat(60)}\n\n` +
    'runtime.js is built by tool/sandbox/build.mjs. Its sandbox document and\n' +
    'worker are derived from vega-app (https://github.com/vega-org/vega-app)\n' +
    'at commit 9ccc0c8fc9f92702fd021f1b6f67e26e30988362, Copyright vega-app\n' +
    'contributors, licensed under the Apache License, Version 2.0, and were\n' +
    'modified by Octo (see tool/sandbox/NOTICE). It also bundles the npm\n' +
    'packages listed below.\n\n' +
    `vega-app (Apache-2.0)\n${'-'.repeat(60)}\n${vegaLicense}\n\n` +
    sections.join('\n');
  writeFileSync(noticesFile, toAscii(text), 'utf8');
  return bundledPackages().length;
};

/** License files sometimes use typographic characters; keep the asset ASCII. */
const toAscii = text =>
  text
    .replace(/[\u2018\u2019]/g, "'")
    .replace(/[\u201c\u201d]/g, '"')
    .replace(/[\u2013\u2014]/g, '-')
    .replace(/\u00a9/g, '(c)')
    .replace(/[^\x00-\x7f]/g, '?');

/**
 * Makes the bundle safe to inline in an HTML <script> element.
 *
 * esbuild never emits `<!--` or `</script` as code (both would be HTML-like
 * comments or element ends), so they only occur inside string, template or
 * regular expression literals; the serializers in dom-serializer and parse5
 * contain `<!--${...}-->` templates. `\x3C` is the same character as `<` in
 * all three literal kinds (and in unicode regexes), so the rewrite does not
 * change behaviour. The result is re-parsed below to prove it is still valid.
 */
const makeInlineSafe = source =>
  source.replace(/<!--/g, '\\x3C!--').replace(/<\/(script)/gi, '\\x3C/$1');

const assertParses = async source => {
  await transform(source, {loader: 'js', logLevel: 'silent'});
};

const assertInlineSafe = source => {
  // The runtime is inlined into <script>...</script> by SandboxHost.
  if (/<\/script/i.test(source) || source.includes('<!--')) {
    throw new Error('runtime contains </script or <!-- and cannot be inlined');
  }
  // esbuild's default charset is ASCII; keep it that way so the asset is
  // safe to embed and to diff.
  if (/[^\x00-\x7f]/.test(source)) {
    throw new Error('runtime contains non-ASCII characters');
  }
};

const main = async () => {
  const workerSource = await bundleFile(join(srcDir, 'sandboxWorker.ts'));
  const documentSource = await bundleFile(join(srcDir, 'sandboxDocument.ts'), {
    __WORKER_SOURCE__: JSON.stringify(workerSource),
  });

  const output =
    '/* Octo provider sandbox runtime. GENERATED by tool/sandbox/build.mjs, do not edit.\n' +
    ' * Derived from vega-app@9ccc0c8 (Apache-2.0); bundles axios and cheerio (MIT) and\n' +
    ' * their dependencies. See tool/sandbox/NOTICE and THIRD_PARTY_NOTICES.txt. */\n' +
    makeInlineSafe(documentSource);
  await assertParses(output);
  assertInlineSafe(output);

  mkdirSync(dirname(outFile), {recursive: true});
  writeFileSync(outFile, output, 'utf8');
  const packages = writeNotices();

  const sha256 = createHash('sha256').update(output, 'utf8').digest('hex');
  const kb = (Buffer.byteLength(output, 'utf8') / 1024).toFixed(1);
  const rel = relative(projectRoot, outFile).split(sep).join('/');
  console.log(`sandbox runtime written to ${rel} (${kb} KB, sha256 ${sha256})`);
  console.log(`worker bundle ${(workerSource.length / 1024).toFixed(1)} KB`);
  console.log(`notices for ${packages} bundled packages written`);
};

main().catch(error => {
  console.error(error);
  process.exit(1);
});
