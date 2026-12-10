// Xcode invokes this for each selected device/simulator slice. Only signed, linked code runs on iOS.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { cloudflaredSource } = require('./cloudflared-source.cjs');
const root = path.resolve(__dirname, '..');

async function build() {
  const cache = path.join(root, 'out', 'ios-connectors');
  const source = await cloudflaredSource(cache);
  const target = path.join(source, 'kamisado');
  fs.mkdirSync(target, { recursive: true });
  for (const name of ['bridge.go', 'exports.go', 'hosting.go', 'bridge_test.go']) {
    fs.copyFileSync(path.join(root, 'native/ios', name), path.join(target, name));
  }
  fs.cpSync(path.join(root, 'native/tunnl/relay'), path.join(target, 'relay'), { recursive: true });
  const dir = path.join(source, 'cmd/cloudflared/tunnel');
  fs.copyFileSync(path.join(root, 'native/ios/cloudflare.go.template'), path.join(dir, 'kamisado_mobile.go'));
  // An embedded library must follow the app lifecycle and avoid process signals and telemetry.
  const cmd = path.join(dir, 'cmd.go');
  const original = fs.readFileSync(cmd, 'utf8');
  for (const needle of ['go waitForSignal(graceShutdownC, log)', 'Dsn:     sentryDSN,']) {
    if (!original.includes(needle)) throw new Error('Review the embedded cloudflared lifecycle for this version.');
  }
  fs.writeFileSync(cmd, original.replace('go waitForSignal(graceShutdownC, log)', '// Shutdown is controlled by the app.')
    .replace('Dsn:     sentryDSN,', 'Dsn:     "",').replace('go notifySystemd(connectedSignal)', '// No systemd on iOS.'));
  if (process.argv.includes('--test')) {
    execFileSync(process.env.GO_BINARY || 'go', ['test', '-mod=readonly', './kamisado/...'], { cwd: source, stdio: 'inherit' });
    return;
  }
  const sdk = process.env.PLATFORM_NAME;
  const arches = process.env.ARCHS?.trim().split(/\s+/);
  if (!['iphonesimulator', 'iphoneos'].includes(sdk) || !arches?.length) throw new Error('Run the iOS build through Xcode.');
  const xcrun = (...args) => execFileSync('xcrun', ['--sdk', sdk, ...args], { encoding: 'utf8' }).trim();
  const sysroot = xcrun('--show-sdk-path');
  const cc = xcrun('--find', 'clang');
  const output = process.env.DERIVED_FILE_DIR;
  const libs = [];
  for (const arch of arches) {
    const goarch = { arm64: 'arm64', x86_64: 'amd64' }[arch];
    if (!goarch) throw new Error('Unsupported iOS architecture: ' + arch);
    const triple = arch + '-apple-ios' + process.env.IPHONEOS_DEPLOYMENT_TARGET + (sdk === 'iphonesimulator' ? '-simulator' : '');
    const flags = '-target ' + triple + ' -isysroot "' + sysroot + '"';
    const lib = path.join(output, 'game-' + arch + '.a');
    execFileSync(process.env.GO_BINARY || 'go', ['build', '-mod=readonly', '-trimpath', '-buildmode=c-archive', '-ldflags=-s -w', '-o', lib, './kamisado'], {
      cwd: source, stdio: 'inherit', env: { ...process.env, GOOS: 'ios', GOARCH: goarch, CGO_ENABLED: '1', CC: '"' + cc + '"', CGO_CFLAGS: flags, CGO_LDFLAGS: flags },
    });
    libs.push(lib);
  }
  execFileSync('xcrun', ['lipo', '-create', ...libs, '-output', path.join(output, 'libKamisadoGame.a')]);
}
build().catch(error => { console.error(error.message); process.exitCode = 1; });
