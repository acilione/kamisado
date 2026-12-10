// Rebuild the checked-in native artwork after changing the Three.js tower.
const fs = require('node:fs/promises');
const path = require('node:path');
const esbuild = require('esbuild');
const { chromium } = require('playwright');

async function bake({ THREE, SceneAssets, makeTower, lightBoard, paintTowerPrint, crownHeight, crownRadius, STANDARD_LAYOUT }) {
  const size = 160, span = 1.25, focusHeight = 0.20;
  const elevations = [40, 50, 60, 70, 80, 90], angles = 6;
  const sides = ['black', 'white'];
  const canvas = (width, height) => Object.assign(document.createElement('canvas'), { width, height });
  const bodies = canvas(angles * size, elevations.length * 4 * size);
  const printSize = 96;
  const prints = canvas(STANDARD_LAYOUT.length * printSize, 16 * printSize);
  const bodyContext = bodies.getContext('2d');
  const printContext = prints.getContext('2d');
  const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
  renderer.setSize(size, size, false);
  renderer.setClearColor(0, 0);
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 0.85;
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFSoftShadowMap;
  const assets = new SceneAssets(Math.min(8, renderer.capabilities.getMaxAnisotropy()));
  const scene = new THREE.Scene();
  lightBoard(scene);
  const ground = new THREE.Mesh(new THREE.PlaneGeometry(4, 4), new THREE.ShadowMaterial({ opacity: 0.22 }));
  ground.rotation.x = -Math.PI / 2;
  ground.receiveShadow = true;
  scene.add(ground);
  const camera = new THREE.OrthographicCamera(-span/2, span/2, span/2, -span/2, 0.1, 15);
  for (const [side, player] of sides.entries()) {
    for (let promoted = 0; promoted <= 1; promoted++) {
      const tower = makeTower(assets, { player, color: 'orange', sumo: promoted }, false);
      scene.add(tower);
      for (const [view, degrees] of elevations.entries()) {
        const pitch = THREE.MathUtils.degToRad(degrees);
        camera.position.set(0, focusHeight + 5 * Math.sin(pitch), 5 * Math.cos(pitch));
        camera.up.set(0, Math.cos(pitch), -Math.sin(pitch));
        camera.lookAt(0, focusHeight, 0);
        const row = (side * 2 + promoted) * elevations.length + view;
        for (let frame = 0; frame < angles; frame++) {
          tower.rotation.y = -THREE.MathUtils.degToRad(frame * 45 / angles);
          renderer.render(scene, camera);
          bodyContext.drawImage(renderer.domElement, frame * size, row * size);
        }
      }
      scene.remove(tower);
    }
    for (let rank = 0; rank <= 3; rank++) {
      for (const [col, color] of STANDARD_LAYOUT.entries()) {
        for (let contrast = 0; contrast <= 1; contrast++) {
          const row = (side * 4 + rank) * 2 + contrast;
          printContext.save();
          printContext.translate(col * printSize, row * printSize);
          printContext.scale(printSize / 256, printSize / 256);
          paintTowerPrint(printContext, { player, color, sumo: rank }, Boolean(contrast));
          printContext.restore();
        }
      }
    }
  }
  assets.dispose();
  ground.geometry.dispose();
  ground.material.dispose();
  renderer.dispose();
  return {
    bodies: bodies.toDataURL('image/webp', 0.95),
    prints: prints.toDataURL('image/png'),
    layout: { size, span, focusHeight, elevations, angles, printSize, crownHeight, crownRadius, colors: STANDARD_LAYOUT },
  };
}

async function main() {
  const root = path.resolve(__dirname, '..');
  const bundle = await esbuild.build({ stdin: { contents: [
    "import * as THREE from 'three';",
    "import * as model from './src/client/tower-model.ts';",
    "import { STANDARD_LAYOUT } from './src/shared/constants.ts';",
    "window.towerArt = { THREE, ...model, STANDARD_LAYOUT };",
  ].join('\n'), resolveDir: root }, bundle: true, write: false });
  const browser = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  try {
    const page = await browser.newPage();
    await page.addScriptTag({ content: bundle.outputFiles[0].text });
    const data = await page.evaluate('(' + bake.toString() + ')(window.towerArt)');
    const folder = path.join(root, 'mobile/android/app/src/main/assets/towers');
    await fs.mkdir(folder, { recursive: true });
    for (const [name, url, mime] of [['bodies.webp', data.bodies, 'image/webp'], ['prints.png', data.prints, 'image/png']]) {
      const prefix = 'data:' + mime + ';base64,';
      if (!url.startsWith(prefix)) throw Error('Could not render ' + name);
      await fs.writeFile(path.join(folder, name), Buffer.from(url.slice(prefix.length), 'base64'));
    }
    await fs.writeFile(path.join(folder, 'layout.json'), JSON.stringify(data.layout, null, 2) + '\n');
  } finally { await browser.close(); }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
