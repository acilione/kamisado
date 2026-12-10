const assert = require('node:assert/strict');
const fs = require('node:fs/promises');
const path = require('node:path');
const { chromium } = require('playwright');
const { startServer } = require('../../dist/server');

async function run() {
  const screenshots = path.resolve(__dirname, '../../out/connection-ui');
  await fs.mkdir(screenshots, { recursive: true });
  const server = await startServer({ port: 0, host: '127.0.0.1' });
  const origin = `http://127.0.0.1:${server.port}`;
  const browser = await chromium.launch({ headless: true });
  try {
    const parent = await browser.newPage();
    const outsider = await browser.newPage();
    const response = await outsider.request.get(origin + '/?hosting=tunnel');
    assert.match(response.headers()['content-security-policy'], /frame-ancestors kamisado-shell:\/\/desktop/);
    await outsider.setContent(`<iframe src="${origin}/?hosting=tunnel"></iframe>`);
    assert.equal(await outsider.frameLocator('iframe').locator('#tunnel-token').count(), 0, 'Arbitrary pages cannot embed the credential form');
    await outsider.close();
    await parent.addInitScript(() => {
      window.requests = []; window.fail = true;
      window.__KAMISADO_START_TUNNEL__ = async request => {
        requests.push(request);
        if (window.fail) throw new Error('tunnl.gg is temporarily unavailable.');
        return 'https://private-match.tunnl.gg';
      };
    });
    await parent.goto(origin + '/?hosting=tunnel');
    const host = parent;
    await host.locator('#create-btn').waitFor();
    assert.equal(await host.locator('#tunnel-provider').inputValue(), 'tunnl', 'New games default to tunnl.gg');
    assert.match(await host.locator('#tunnel-selection').textContent(), /tunnl.gg/);
    await host.locator('#color-mode').selectOption('black');
    await host.locator('#create-btn').click();
    await host.locator('#tunnel-status').filter({ hasText: 'temporarily unavailable' }).waitFor();
    assert.equal(await host.locator('#tunnel-options').evaluate(element => element.open), true, 'A failed connection reveals the provider settings');
    assert.equal(await host.locator('#game-screen').isVisible(), false, 'Failure must leave settings available without a lobby or board');
    assert.equal(await host.locator('#create-btn').isEnabled(), true);
    await parent.evaluate(() => window.fail = false);
    await host.locator('#create-btn').click();
    await host.locator('#share-link').waitFor();
    const link = await host.locator('#share-link').inputValue();
    assert.match(link, /^https:\/\/private-match\.tunnl\.gg\/game\/[a-f0-9]{12}$/);
    assert.equal(await host.locator('#board').isVisible(), false, 'Waiting lobby does not display the board');
    assert.deepEqual(await parent.evaluate(() => requests.map(r => r.mode)), ['tunnl', 'tunnl']);
    const guest = await browser.newPage();
    await guest.goto(link.replace('https://private-match.tunnl.gg', origin));
    await guest.locator('#board').waitFor();
    await host.locator('.cell[data-r="0"][data-c="0"]').click();
    await host.locator('.cell[data-r="1"][data-c="0"]').click();
    await guest.locator('.cell[data-r="1"][data-c="0"] .piece').waitFor();
    // A second host uses the same settings panel for ngrok, with credentials sent only to its shell.
    const ngrokParent = await browser.newPage();
    await ngrokParent.addInitScript(() => {
      window.requests = [];
      window.__KAMISADO_START_TUNNEL__ = async request => { requests.push(request); return 'https://host.ngrok-free.app'; };
    });
    await ngrokParent.goto(origin + '/?hosting=tunnel');
    const ngrok = ngrokParent;
    await ngrok.locator('#tunnel-options summary').click();
    await ngrok.locator('#tunnel-provider').selectOption('ngrok');
    assert.match(await ngrok.locator('#tunnel-selection').textContent(), /ngrok/);
    await ngrokParent.setViewportSize({ width: 390, height: 844 });
    const settingsFrame = ngrokParent.mainFrame();
    assert.equal(await settingsFrame.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, 'Connection settings fit a phone screen');
    await ngrok.locator('#tunnel-options').screenshot({ path: path.join(screenshots, 'mobile-ngrok.png') });
    await ngrok.locator('#tunnel-provider').selectOption('cloudflare');
    assert.equal(await ngrok.locator('#tunnel-ngrok').isVisible(), false);
    await ngrok.locator('#tunnel-options').screenshot({ path: path.join(screenshots, 'mobile-cloudflare.png') });
    await ngrok.locator('#tunnel-provider').selectOption('ngrok');
    await ngrok.locator('#tunnel-token').fill('fake-host-only-token');
    await ngrok.locator('#create-btn').click();
    await ngrok.locator('#share-link').waitFor();
    assert.match(await ngrok.locator('#share-link').inputValue(), /^https:\/\/host\.ngrok-free\.app\/game\//);
    assert.equal(await ngrok.locator('#tunnel-token').inputValue(), '');
    assert.deepEqual(await ngrokParent.evaluate(() => requests), [{ mode: 'ngrok', authToken: 'fake-host-only-token' }]);
    await settingsFrame.evaluate(() => { localStorage.clear(); sessionStorage.clear(); });
    await settingsFrame.goto(origin + '/?hosting=tunnel');
    await ngrok.locator('#tunnel-options summary').click();
    await ngrok.locator('#tunnel-provider').selectOption('ngrok');
    await ngrok.locator('#tunnel-token').fill('must-not-leak');
    await ngrok.locator('#tunnel-provider').selectOption('tunnl');
    assert.equal(await ngrok.locator('#tunnel-ngrok').isVisible(), false);
    assert.match(await ngrok.locator('#tunnel-selection').textContent(), /tunnl.gg/);
    await ngrok.locator('#tunnel-options').screenshot({ path: path.join(screenshots, 'mobile-tunnl.png') });
    await ngrok.locator('#create-btn').click();
    await ngrok.locator('#share-link').waitFor();
    assert.deepEqual(await ngrokParent.evaluate(() => requests.at(-1)), { mode: 'tunnl' });
    console.log('Tunnel UI passed: default tunnl.gg, retry, guest join and move, Cloudflare selection, ngrok token isolation.');
  } finally { await browser.close(); await server.close(); }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
