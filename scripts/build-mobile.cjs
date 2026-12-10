const fs = require('node:fs');
const path = require('node:path');
const esbuild = require('esbuild');
const release = process.argv.includes('--release');

const root = path.resolve(__dirname, '..');
const webOnly = process.argv.includes('--web');
const destination = path.join(root, webOnly ? 'out/web' : 'out/mobile');
fs.rmSync(destination, { recursive: true, force: true });
fs.mkdirSync(destination, { recursive: true });
// Build the standalone web client used by the website and browser tests.
const html = fs.readFileSync(path.join(root, 'public/index.html'), 'utf8').replace(/\r\n/g, '\n')
  .replace('    <script src="/socket.io/socket.io.js"></script>\n', '')
  .replace('    <script src="/runtime-config.js"></script>\n', '')
  .replace('/client.js', '/mobile.js');
const standaloneHtml = html.replace(/(src|href)="\/(mobile\.js|style\.css|realistic\.css)"/g, '$1="./$2"');
fs.writeFileSync(path.join(destination, 'index.html'), standaloneHtml);
for (const file of ['style.css', 'realistic.css']) {
  const css = fs.readFileSync(path.join(root, 'public', file), 'utf8');
  fs.writeFileSync(path.join(destination, file), release
    ? esbuild.transformSync(css, { loader: 'css', minify: true, legalComments: 'inline' }).code : css);
}
fs.cpSync(path.join(root, 'public/licenses'), path.join(destination, 'licenses'), { recursive: true });
const common = { absWorkingDir: root, bundle: true, platform: 'browser', format: 'iife',
  target: ['chrome100', 'safari15.4'], minify: release, legalComments: 'inline' };
const worker = esbuild.buildSync({ ...common, entryPoints: ['src/mobile/ai-worker.ts'], write: false });
esbuild.buildSync({ ...common, entryPoints: ['src/mobile/main.ts'], outfile: path.join(destination, 'mobile.js'),
  define: { KAMISADO_AI_WORKER_SOURCE: JSON.stringify(worker.outputFiles[0].text) } });
console.log('Standalone assets built in ' + path.relative(root, destination) + (release ? ' (optimized)' : ' (debug)'));
if (webOnly) process.exit(0);
// Android serves this separate bundle to browser guests.
const guestRoot = path.join(root, 'mobile/android/app/src/main/assets/tunnel');
fs.mkdirSync(guestRoot, { recursive: true });
fs.writeFileSync(path.join(guestRoot, 'index.html'), html.replace('/mobile.js', '/guest.js'));
for (const file of ['style.css', 'realistic.css']) fs.copyFileSync(path.join(destination, file), path.join(guestRoot, file));
esbuild.buildSync({ ...common, entryPoints: ['src/mobile/tunnel-guest.ts'], outfile: path.join(guestRoot, 'guest.js') });

const runtime = path.join(root, 'mobile/android/app/src/main/assets/engine');
fs.mkdirSync(runtime, { recursive: true });
fs.cpSync(path.join(root, 'public/licenses'), path.join(runtime, 'licenses'), { recursive: true });
esbuild.buildSync({ ...common, entryPoints: ['src/mobile/native-engine.ts'], outfile: path.join(runtime, 'engine.js'),
  define: { KAMISADO_AI_WORKER_SOURCE: JSON.stringify(worker.outputFiles[0].text) } });
fs.writeFileSync(path.join(runtime, 'index.html'), '<!doctype html><meta charset="utf-8"><script defer src="engine.js"></script>');
if (process.argv.includes('--sync')) {
  const iosAssets = path.join(root, 'mobile/ios/App/App/public');
  fs.rmSync(iosAssets, { recursive: true, force: true });
  fs.cpSync(destination, path.join(iosAssets, 'legacy'), { recursive: true });
  fs.cpSync(runtime, path.join(iosAssets, 'engine'), { recursive: true });
  fs.cpSync(guestRoot, path.join(iosAssets, 'tunnel'), { recursive: true });
  fs.cpSync(path.join(root, 'mobile/android/app/src/main/assets/towers'), path.join(iosAssets, 'towers'), { recursive: true });
}
