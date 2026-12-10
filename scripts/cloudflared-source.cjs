const fs = require('node:fs/promises');
const path = require('node:path');
const { createHash } = require('node:crypto');
const version = '2026.10.0';
const sourceHash = '60203c146da07015fda8b1c583939828913f1310d63716666124a89c0f86bd8c';
async function cloudflaredSource(cache) {
  await fs.mkdir(cache, { recursive: true });
  const archive = path.join(cache, `cloudflared-${version}.tar.gz`);
  let data = await fs.readFile(archive).catch(() => null);
  if (!data || createHash('sha256').update(data).digest('hex') !== sourceHash) {
    const response = await fetch(`https://github.com/cloudflare/cloudflared/archive/refs/tags/${version}.tar.gz`, { signal: AbortSignal.timeout(120000) });
    if (!response.ok) throw new Error('Could not download Cloudflare source.');
    data = Buffer.from(await response.arrayBuffer());
    if (createHash('sha256').update(data).digest('hex') !== sourceHash) throw new Error('Cloudflare source verification failed.');
    await fs.writeFile(archive, data);
  }
  require('node:child_process').execFileSync('tar', ['-xzf', archive, '-C', cache]);
  return path.join(cache, `cloudflared-${version}`);
}
module.exports = { cloudflaredSource, version };
