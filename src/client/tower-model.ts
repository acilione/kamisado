import * as THREE from 'three';
import type { Piece, PieceColor } from '../shared/types.js';
import { REALISTIC_COLORS, COLOR_CHARACTER_PATHS, CHARACTER_VIEWBOX } from './realistic-art.js';

/** Resources shared by all meshes drawn with one renderer. */
export class SceneAssets {
    private readonly textures = new Map<string, THREE.CanvasTexture>();
    readonly materials = new Map<string, THREE.Material>();
    private readonly geometries = new Map<string, THREE.BufferGeometry>();

    constructor(private readonly anisotropy: number) {}

    geometry<T extends THREE.BufferGeometry>(key: string, create: () => T): T {
        if (!this.geometries.has(key)) this.geometries.set(key, create());
        return this.geometries.get(key) as T;
    }

    material(key: string, options: THREE.MeshStandardMaterialParameters): THREE.MeshStandardMaterial {
        if (!this.materials.has(key)) this.materials.set(key, new THREE.MeshStandardMaterial(options));
        return this.materials.get(key) as THREE.MeshStandardMaterial;
    }

    texture(key: string, width: number, height: number, paint: (ctx: CanvasRenderingContext2D) => void): THREE.CanvasTexture {
        const cached = this.textures.get(key);
        if (cached) return cached;
        const canvas = document.createElement('canvas');
        canvas.width = width;
        canvas.height = height;
        const ctx = canvas.getContext('2d');
        if (!ctx) throw new Error('Canvas textures are unavailable');
        paint(ctx);
        const texture = new THREE.CanvasTexture(canvas);
        texture.colorSpace = THREE.SRGBColorSpace;
        texture.anisotropy = this.anisotropy;
        this.textures.set(key, texture);
        return texture;
    }

    dispose(): void {
        this.geometries.forEach(geometry => geometry.dispose());
        this.materials.forEach(material => material.dispose());
        this.textures.forEach(texture => texture.dispose());
    }
}

export function lightBoard(scene: THREE.Scene): void {
    scene.add(new THREE.HemisphereLight('#f1e9dd', '#554839', 1.3));
    const key = new THREE.DirectionalLight('#fff4de', 2);
    key.position.set(-5, 11, 6);
    key.castShadow = true;
    key.shadow.mapSize.set(2048, 2048);
    Object.assign(key.shadow.camera, { left: -7, right: 7, top: 7, bottom: -7, near: 0.5, far: 30 });
    key.shadow.normalBias = 0.025;
    key.shadow.bias = -0.0001;
    scene.add(key);
    const fill = new THREE.DirectionalLight('#dce8f9', 0.5);
    fill.position.set(5, 6, -4);
    scene.add(fill);
}

export function paintMark(ctx: CanvasRenderingContext2D, color: PieceColor, x: number, y: number, size: number, ink: string): void {
    ctx.save();
    ctx.translate(x, y);
    ctx.scale(size / CHARACTER_VIEWBOX, size / CHARACTER_VIEWBOX);
    ctx.fillStyle = ink;
    ctx.fill(new Path2D(COLOR_CHARACTER_PATHS[color]));
    ctx.restore();
}

export const crownRadius = 0.239;
export const crownHeight = 0.477;
type Tower = Pick<Piece, 'player' | 'color' | 'sumo'>;

/** Print alone, on a transparent 256-pixel canvas, or directly onto the crown material. */
export function paintTowerPrint(ctx: CanvasRenderingContext2D, piece: Tower, highContrast = false): void {
    const ivory = piece.player === 'white';
    const printedInk = ivory ? new THREE.Color(REALISTIC_COLORS[piece.color]).multiplyScalar(0.62).getStyle() : REALISTIC_COLORS[piece.color];
    if (highContrast) {
        ctx.save();
        ctx.translate(45, piece.sumo ? 27 : 45);
        ctx.scale(166 / CHARACTER_VIEWBOX, 166 / CHARACTER_VIEWBOX);
        ctx.lineWidth = 1.55;
        ctx.lineJoin = 'round';
        ctx.strokeStyle = ivory ? '#fff7de' : '#151714';
        ctx.stroke(new Path2D(COLOR_CHARACTER_PATHS[piece.color]));
        ctx.restore();
    }
    paintMark(ctx, piece.color, 45, piece.sumo ? 27 : 45, 166,
        highContrast ? (ivory ? '#352d25' : '#fff3d4') : printedInk);
    if (piece.sumo > 0) {
        ctx.fillStyle = ivory ? '#443b29' : '#eedcbc';
        ctx.font = 'bold 38px Georgia, serif';
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillText(String(piece.sumo), 128, 217);
    }
}

export function makeTower(assets: SceneAssets, piece: Tower, print = true): THREE.Group {
    const group = new THREE.Group();
    const ivory = piece.player === 'white';
    const masonry = assets.texture(`masonry-${piece.player}`, 256, 64, ctx => {
        ctx.fillStyle = ivory ? '#e7e1d4' : '#272825';
        ctx.fillRect(0, 0, 256, 64);
        ctx.strokeStyle = ivory ? '#9c988e' : '#10110f';
        ctx.lineWidth = 1.6;
        for (let x = 0; x < 256; x += 32) {
            ctx.beginPath(); ctx.moveTo(x, 2); ctx.lineTo(x, 62); ctx.stroke();
        }
        ctx.strokeStyle = ivory ? '#faf6ea' : '#51534c';
        ctx.lineWidth = 1;
        ctx.beginPath(); ctx.moveTo(0, 5); ctx.lineTo(256, 5); ctx.stroke();
        ctx.fillStyle = ivory ? 'rgba(90,84,72,0.11)' : 'rgba(205,201,180,0.08)';
        for (let i = 0; i < 120; i++) {
            ctx.fillRect((i * 71) % 256, (i * 29) % 64, 1, 1);
        }
    });
    const stone = assets.material(`stone-${piece.player}`, { map: masonry, roughness: ivory ? 0.76 : 0.49 });
    const lip = assets.material(`stone-lip-${piece.player}`, { color: ivory ? '#e5dfd0' : '#32332e', roughness: 0.58 });
    for (let level = 0; level < 4; level++) {
        const radius = 0.375 - level * 0.027;
        const tier = new THREE.Mesh(
            assets.geometry(`tower-tier-${level}`, () => new THREE.CylinderGeometry(radius - 0.023, radius, 0.115, 8, 1, false, Math.PI / 8)),
            stone,
        );
        tier.position.y = level * 0.111 + 0.0575;
        tier.castShadow = true;
        tier.receiveShadow = true;
        group.add(tier);
        const rim = new THREE.Mesh(
            assets.geometry(`tower-lip-${level}`, () => new THREE.CylinderGeometry(radius + 0.002, radius + 0.002, 0.017, 8, 1, false, Math.PI / 8)),
            lip,
        );
        rim.position.y = level * 0.111 + 0.014;
        rim.castShadow = true;
        group.add(rim);
    }
    const topRing = new THREE.Mesh(
        assets.geometry('tower-crown-ring', () => new THREE.CylinderGeometry(0.278, 0.291, 0.043, 8, 1, false, Math.PI / 8)), lip,
    );
    topRing.position.y = 0.454;
    topRing.castShadow = true;
    group.add(topRing);
    for (let i = 0; i < 8; i++) {
        const angle = i * Math.PI / 4;
        const battlement = new THREE.Mesh(assets.geometry('battlement', () => new THREE.BoxGeometry(0.076, 0.102, 0.074)), stone);
        battlement.position.set(Math.sin(angle) * 0.256, 0.506, Math.cos(angle) * 0.256);
        battlement.rotation.y = angle;
        battlement.castShadow = true;
        group.add(battlement);
    }
    const labelTexture = assets.texture(`tower-label-${piece.player}-${print ? piece.color + piece.sumo : 'blank'}`, 256, 256, ctx => {
        ctx.fillStyle = ivory ? '#ece6d7' : '#1e211f';
        ctx.fillRect(0, 0, 256, 256);
        ctx.strokeStyle = ivory ? '#b4aa93' : '#52544b';
        ctx.lineWidth = 4;
        ctx.beginPath(); ctx.arc(128, 128, 118, 0, Math.PI * 2); ctx.stroke();
        if (print) paintTowerPrint(ctx, piece);
    });
    const label = new THREE.Mesh(
        assets.geometry('tower-label', () => new THREE.CircleGeometry(crownRadius, 48)),
        assets.material(`tower-label-${piece.player}-${print ? piece.color + piece.sumo : 'blank'}`, { map: labelTexture, roughness: 0.78 }),
    );
    label.rotation.x = -Math.PI / 2;
    label.rotation.z = ivory ? 0 : Math.PI;
    label.position.y = crownHeight;
    group.add(label);
    if (piece.sumo > 0) {
        const sumoRing = new THREE.Mesh(
            assets.geometry('sumo-ring', () => new THREE.TorusGeometry(0.331, 0.018, 6, 8)),
            assets.material('sumo-metal', { color: '#b8a36b', roughness: 0.37, metalness: 0.65 }),
        );
        sumoRing.rotation.x = -Math.PI / 2;
        sumoRing.rotation.z = Math.PI / 8;
        sumoRing.position.y = 0.23;
        group.add(sumoRing);
    }
    return group;
}
