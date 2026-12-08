import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { machine, release } from 'node:os';
import { join } from 'node:path';
import { parseLine, validate, writeJson } from './results.mjs';

const [work, output, mode, runs, avd, gpu] = process.argv.slice(2);
const read = (name) => readFileSync(join(work, name), 'utf8').trim();
const lines = (name) => read(name).split(/\r?\n/);
const results = [];
for (let run = 1; run <= Number(runs); run++) {
  const events = lines(`time-${run}.log`).map(parseLine).filter(Boolean);
  const amStart = read(`am-${run}`);
  const memory = read(`memory-${run}`);
  const pssKiB = Number(memory.match(/TOTAL PSS:\s+(\d+)/)?.[1] ??
    memory.match(/^\s*TOTAL\s+(\d+)/m)?.[1]);
  const startupMs = Object.fromEntries([...amStart.matchAll(/^(\w+Time):\s+(\d+)/gm)]
    .map(([, name, ms]) => [name, Number(ms)]));
  if (!Number.isFinite(pssKiB) || !Number.isFinite(startupMs.WaitTime)) {
    throw new Error(`Missing Android PSS or am start -W output on run ${run}`);
  }
  results.push({ run, startupMs, amStart, endPssKiB: pssKiB, scenarios: validate(events, mode) });
}

await writeJson(output, {
  schema: 1,
  platform: 'android',
  mode,
  recordedAt: new Date().toISOString(),
  machine: {
    architecture: machine(),
    kernel: release(),
    cpu: execFileSync('lscpu', { encoding: 'utf8' }).match(/^Model name:\s+(.+)$/m)?.[1] ?? null,
  },
  flutter: JSON.parse(read('flutter.json')),
  settings: {
    avd, cores: 2, ramMiB: 2048, gpu, vulkan: false, api: Number(read('api')),
    emulator: lines('emulator-version')[0],
    abi: read('abi'), size: read('size'), density: read('density'),
    guestMemory: lines('guest-memory')[0], guestOnlineCpus: read('guest-cpus'),
  },
  results,
});
