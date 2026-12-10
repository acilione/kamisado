const fs = require('node:fs/promises');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');
const { MakerZIP } = require('@electron-forge/maker-zip');

// cross-zip uses the removed recursive fs.rmdir on Windows. The system tar
// writes ZIP directly and preserves the same archive layout as the other makers.
class WindowsPortableZip extends MakerZIP {
  async make({ dir, makeDir, packageJSON, targetArch, targetPlatform }) {
    const archive = path.join(makeDir, 'zip', targetPlatform, targetArch,
      `${path.basename(dir)}-${packageJSON.version}.zip`);
    await this.ensureFile(archive);
    await promisify(execFile)('tar.exe', ['-a', '-cf', archive, '-C', dir, '.'], { windowsHide: true });
    return [archive];
  }
}

module.exports = {
  packagerConfig: {
    asar: {
      unpack: '**/*.node',
      unpackDir: 'desktop/connectors',
    },
    executableName: 'Kamisado',
    protocols: [{ name: 'Kamisado invitation', schemes: ['kamisado'] }],
    ignore: [
      /^\/\.git($|\/)/,
      /^\/\.github($|\/)/,
      /^\/src($|\/)/,
      /^\/tests($|\/)/,
      /^\/ref_imgs($|\/)/,
      /^\/scripts($|\/)/,
      /^\/out($|\/)/,
      /^\/mobile($|\/)/,
      /^\/native($|\/)/,
      /^\/node_modules\/@capacitor($|\/)/,
    ],
  },
  hooks: {
    postPackage: async (_config, { outputPaths }) => {
      // Keep the offline guide beside the executable so ZIP users see it before launching.
      // The source copy also remains inside app.asar for installed applications.
      await Promise.all(outputPaths.map(directory => fs.copyFile(
        path.join(__dirname, 'desktop', 'START-HERE.txt'),
        path.join(directory, 'START-HERE.txt'),
      )));
    },
  },
  rebuildConfig: {},
  makers: [
    new WindowsPortableZip({}, ['win32']),
    {
      name: '@electron-forge/maker-zip',
      platforms: ['darwin', 'linux'],
      config: {},
    },
  ],
};
