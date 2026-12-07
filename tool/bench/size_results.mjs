import { execFileSync } from 'node:child_process';
import { readFile, readdir, stat } from 'node:fs/promises';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';
import { writeJson } from './results.mjs';

const [work, output] = process.argv.slice(2);
const android = {};
for (const abi of ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'universal']) {
  const bytes = (await stat(join(work, abi + '.apk'))).size;
  if (abi === 'universal') {
    android[abi] = { bytes };
    continue;
  }
  const report = (await readFile(join(work, abi + '.path'), 'utf8')).trim();
  const analysis = JSON.parse(await readFile(report, 'utf8'));
  android[abi] = { bytes, topDartPackages: dartPackages(analysis) };
}
const files = await listFiles(join(work, 'web'));
const web = { files: files.length, bytes: 0, gzipBytes: 0, main: {} };
for (const file of files) {
  const data = await readFile(file);
  const compressed = gzipSync(data, { level: 9 });
  web.bytes += data.length;
  web.gzipBytes += compressed.length;
  if (/\/main\.dart(?:\.[^/]+)?\.js$/.test(file)) {
    web.main = { bytes: data.length, gzipBytes: compressed.length };
  }
}
if (!web.main.bytes) throw new Error('No compiled web entrypoint found');

await writeJson(output, {
  schema: 1,
  mode: 'release',
  recordedAt: new Date().toISOString(),
  flutter: JSON.parse(execFileSync('flutter', ['--version', '--machine'], { encoding: 'utf8' })),
  android,
  web,
});

async function listFiles(directory) {
  const entries = await readdir(directory, { withFileTypes: true });
  return (await Promise.all(entries.map(entry => {
    const path = join(directory, entry.name);
    return entry.isDirectory() ? listFiles(path) : [path];
  }))).flat();
}

function dartPackages(analysis) {
  const packages = new Map();
  function scan(node, insidePackage = false) {
    const name = node.n ?? node.name ?? '';
    const match = typeof name === 'string' && name.match(/^package:([^/]+)(?:\/|$)/);
    if (match && !insidePackage) {
      packages.set(match[1], (packages.get(match[1]) ?? 0) + subtreeBytes(node));
      return;
    }
    for (const child of node.children ?? []) scan(child);
  }
  scan(analysis);
  if (!packages.size) throw new Error('No Dart package nodes in Flutter size analysis');
  return [...packages].sort((a, b) => b[1] - a[1]).slice(0, 10)
    .map(([packageName, bytes]) => ({ package: packageName, bytes }));
}

function subtreeBytes(node) {
  return node.value ?? node.size ?? (node.children ?? []).reduce((sum, child) => sum + subtreeBytes(child), 0);
}
