// Renders the launcher and web icons from icon.svg and full.svg (see icon.py).
// Run from the repo root with sharp installed: node tool/icon/render.mjs
import sharp from 'sharp';
import { mkdirSync } from 'node:fs';

const tile = 'tool/icon/icon.svg';
const full = 'tool/icon/full.svg';
const png = async (src, size, path) => {
  mkdirSync(path.split('/').slice(0, -1).join('/'), { recursive: true });
  await sharp(src, { density: 600 }).resize(size, size).png().toFile(path);
};

const dpi = { mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 };
for (const [d, scale] of Object.entries(dpi)) {
  // Legacy launchers (before Android 8) show the tile as is.
  await png(tile, 48 * scale, `android/app/src/main/res/mipmap-${d}/ic_launcher.png`);
  // Adaptive icons: the launcher cuts its own shape out of this 108dp layer.
  await png(full, 108 * scale, `android/app/src/main/res/drawable-${d}/ic_launcher_background.png`);
}
for (const s of [192, 512]) {
  await png(tile, s, `web/icons/Icon-${s}.png`);
  await png(full, s, `web/icons/Icon-maskable-${s}.png`);
}
await png(tile, 32, 'web/favicon.png');
console.log('icons written');
