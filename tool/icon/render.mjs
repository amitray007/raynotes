// Renders the launcher and web icons from icon.svg and foreground.svg.
// Copy it next to a node_modules with sharp and run it from the repo root.
import sharp from 'sharp';
import { mkdirSync } from 'node:fs';
const icon = 'tool/icon/icon.svg';
const fg = 'tool/icon/foreground.svg';
const out = async (src, size, path, pad = 0) => {
  mkdirSync(path.split('/').slice(0, -1).join('/'), { recursive: true });
  const inner = Math.round(size * (1 - pad));
  const img = sharp(src, { density: 600 }).resize(inner, inner);
  await (pad ? img.extend({ top: (size - inner) / 2, bottom: (size - inner) / 2, left: (size - inner) / 2, right: (size - inner) / 2, background: { r: 0, g: 0, b: 0, alpha: 0 } }) : img).png().toFile(path);
};
const legacy = { mdpi: 48, hdpi: 72, xhdpi: 96, xxhdpi: 144, xxxhdpi: 192 };
for (const [d, s] of Object.entries(legacy)) {
  await out(icon, s, `android/app/src/main/res/mipmap-${d}/ic_launcher.png`);
  await out(fg, Math.round(s * 2.25), `android/app/src/main/res/drawable-${d}/ic_launcher_foreground.png`);
}
for (const s of [192, 512]) {
  await out(icon, s, `web/icons/Icon-${s}.png`);
  await out(icon, s, `web/icons/Icon-maskable-${s}.png`);
}
await out(icon, 32, 'web/favicon.png');
console.log('icons written');
