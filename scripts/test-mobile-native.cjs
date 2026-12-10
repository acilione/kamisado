// Exercise the installed APK through Android accessibility, including release builds.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
function adb(...args) {
  const port = process.env.ANDROID_ADB_SERVER_PORT;
  return execFileSync(process.env.ADB || 'adb', [...(port ? ['-P', port] : []), ...args],
    { encoding: 'utf8', timeout: 20000, maxBuffer: 2 * 1024 * 1024, windowsHide: true });
}
const activity = 'io.github.acilione.kamisado/.MainActivity';
function nodes() {
  const dump = adb('exec-out', 'uiautomator', 'dump', '/dev/tty');
  return Array.from(dump.matchAll(/<node ([^>]+)>/g), ([, attributes]) =>
    Object.fromEntries([...attributes.matchAll(/([\w-]+)="([^"]*)"/g)].map(([, key, value]) => [key, value])));
}
async function find(match, timeout = 12000) {
  const deadline = Date.now() + timeout;
  do {
    const node = nodes().find(match);
    if (node) return node;
    await wait(200);
  } while (Date.now() < deadline);
  throw Error('Android control unavailable: ' + match);
}
function label(value) {
  return node => node.text.trim() === value || node['content-desc'] === value;
}
function tap(node) {
  const [l, t, r, b] = node.bounds.match(/\d+/g).map(Number);
  adb('shell', 'input', 'tap', String((l + r) >> 1), String((t + b) >> 1));
}
async function choose(control, value) {
  tap(await find(node => node['content-desc'] === control));
  tap(await find(label(value)));
}
async function settings() {
  if (!nodes().some(n => n['content-desc'] === 'Your side')) tap(await find(label('Expand match settings')));
  await choose('Your side', 'Black');
  await choose('Starting positions', 'Standard');
  tap(await find(label('Collapse match settings')));
}
async function main() {
  adb('shell', 'am', 'start', '-W', '-n', activity);
  tap(await find(label('Computer')));
  await settings();
  tap(await find(n => label('Start game')(n) && n.enabled === 'true'));
  const cell = address => n => n['content-desc'].startsWith(address + ',');
  tap(await find(cell('A1')));
  const target = await find(n => cell('A2')(n) && n['content-desc'].includes('legal destination'));
  tap(target);
  await find(n => cell('A2')(n) && n['content-desc'].includes('black'));
  await find(n => n.text.startsWith('Your turn') && n.text.includes('Move'), 30000);
  for (const option of ['Symbols', '3D view']) {
    const before = await find(label(option));
    tap(before);
    assert.notEqual((await find(label(option))).checked, before.checked, option);
  }
  assert.ok((await find(cell('A2')))['content-desc'].includes('black'));
  adb('shell', 'input', 'keyevent', '4');
  tap(await find(n => n.text.toLowerCase() === 'leave'));
  await find(label('Start game'));
  console.log('Native Android passed: offline AI reply, legal destinations, accessible board, symbols, projection and exit.');
}
module.exports = { activity, adb, nodes, find, label, tap, choose, settings };
if (require.main === module) main().catch(error => { console.error(error); process.exitCode = 1; });
