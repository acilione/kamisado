const { spawnSync } = require('node:child_process');
const path = require('node:path');
const cwd = path.resolve(__dirname, '../mobile/android');
const win = process.platform === 'win32';
const result = spawnSync(win ? 'gradlew.bat' : './gradlew', ['assembleDebug'], { cwd, shell: win, stdio: 'inherit' });
process.exitCode = result.status ?? 1;
