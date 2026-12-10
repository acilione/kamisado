// Starts a temporary public match on an unlocked test device. Run from its main menu.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');
const { adb, activity, nodes, find, label, tap, choose, settings } = require('./test-mobile-native.cjs');
async function run() {
  adb('shell', 'am', 'start', '-W', '-n', activity);
  tap(await find(label('Host game')));
  await settings();
  await choose('Invitation service', process.env.TUNNEL_PROVIDER === 'cloudflare' ? 'Cloudflare' : 'tunnl.gg');
  const browser = await chromium.launch({ executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE });
  let forward;
  let closing = false;
  try {
    tap(await find(n => n.text.startsWith('Create game')));
    const result = await find(n => /^https:\/\//.test(n.text) || /did not connect|could not|missing the selected connector/i.test(n.text), 90000);
    if (!result.text.startsWith('https://')) throw Error(result.text);
    assert.ok(!nodes().some(n => n['content-desc'].startsWith('A1,')), 'Lobby keeps board hidden');
    const guest = await browser.newPage();
    if (process.env.ANDROID_TUNNEL_LOCAL_CHECK === '1') {
      // Exercise the real phone listener behind the connector even on networks that filter public tunnels.
      const args = adb('shell', 'ps', '-A', '-w', '-o', 'ARGS').split('\n').find(line =>
        line.includes('libcloudflared.so tunnel') || line.includes('libtunnl.so --port'));
      const port = args?.match(/(?:--url http:\/\/127\.0\.0\.1:|--port )(\d+)/)?.[1];
      assert.ok(port, 'Test device must expose its connector command line through adb');
      forward = adb('forward', 'tcp:0', 'tcp:' + port).trim();
      const origin = new URL(result.text).origin;
      await guest.route(origin + '/**', async route => {
        const request = route.request();
        try {
          const response = await guest.request.fetch('http://127.0.0.1:' + forward + new URL(request.url()).pathname, {
            method: request.method(), data: request.postDataBuffer() ?? undefined, headers: request.headers(),
          });
          await route.fulfill({ response });
        } catch (error) {
          if (!closing) await route.abort().catch(() => {});
        }
      });
    }
    const deadline = Date.now() + 90000;
    for (;;) {
      try { await guest.goto(result.text, { timeout: 20000 }); break; }
      catch (error) {
        if (Date.now() >= deadline) throw error;
        await new Promise(resolve => setTimeout(resolve, 2000));
      }
    }
    const welcome = guest.getByRole('button', { name: /continue|visit/i });
    await Promise.race([welcome.waitFor().then(() => welcome.click()), guest.locator('#board').waitFor()]);
    await guest.locator('#board').waitFor();
    tap(await find(n => n['content-desc'].startsWith('A1,')));
    tap(await find(n => n['content-desc'].startsWith('A2,') && n['content-desc'].includes('legal destination')));
    await guest.locator('.cell[data-r="1"][data-c="0"] .piece.black').waitFor();
    await guest.locator('.cell[data-r="7"][data-c="2"]').click();
    await guest.locator('.cell[data-r="6"][data-c="2"]').click();
    await find(n => n['content-desc'].startsWith('C7,') && n['content-desc'].includes('white'));
    await guest.reload();
    await guest.locator('.cell[data-r="6"][data-c="2"] .piece.white').waitFor();
    assert.equal(await guest.evaluate(async () => (await fetch('/engine.js')).status), 404);
    closing = true;
    await guest.close();
    adb('shell', 'input', 'keyevent', '4');
    tap(await find(n => n.text.toLowerCase() === 'leave'));
    await find(n => n.text.startsWith('Create game'));
    tap(await find(n => n.text.startsWith('Create game')));
    await find(n => n.text === 'Waiting for your friend', 90000);
    // Back also reaches the cancellation dialog on short screens where the QR fills the lobby.
    adb('shell', 'input', 'keyevent', '4');
    tap(await find(n => n.text.toLowerCase() === 'leave'));
    await find(n => n.text.startsWith('Create game'));
    assert.doesNotMatch(adb('shell', 'ps', '-A', '-w', '-o', 'ARGS'), /lib(?:cloudflared\.so tunnel|tunnl\.so --port)/);
    console.log('Native Android closed the cancelled lobby and connector.');
    console.log('Native Android hosted two moves and a guest reconnect over ' + (forward ? 'an ADB-forwarded test connection.' : 'a public invitation.'));
  } finally {
    closing = true;
    await browser.close();
    if (forward) adb('forward', '--remove', 'tcp:' + forward);
    const current = nodes();
    if (current.some(n => n['content-desc'].startsWith('A1,') || n.text === 'Waiting for your friend')) {
      adb('shell', 'input', 'keyevent', '4');
      tap(await find(n => n.text.toLowerCase() === 'leave'));
    }
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
