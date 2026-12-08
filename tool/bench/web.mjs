#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { createReadStream, existsSync } from 'node:fs';
import { mkdir, open, stat } from 'node:fs/promises';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { homedir, machine, release } from 'node:os';
import { dirname, join, resolve, sep } from 'node:path';
import { parseArgs } from 'node:util';
import { parseLine, validate, writeJson } from './results.mjs';

const { values } = parseArgs({
  options: {
    output: { type: 'string', default: 'build/bench/web.json' },
    mode: { type: 'string', default: 'profile' },
    runs: { type: 'string', default: '2' },
    rates: { type: 'string', default: '1,6' },
    trace: { type: 'string' },
    'skip-build': { type: 'boolean' },
  },
});
const mode = values.mode;
const runs = Number(values.runs);
const rates = values.rates.split(',').map(Number);
if (!['profile', 'debug'].includes(mode) || !Number.isSafeInteger(runs) || runs < 1 ||
    rates.some(rate => !Number.isFinite(rate) || rate < 1) || (values.trace && mode !== 'profile')) {
  throw new Error('Use --mode profile|debug, --runs N, --rates 1,6 and optional profile --trace FILE.');
}
const build = resolve(`build/bench/web-${mode}`);
const chrome = process.env.CHROME || '/usr/bin/google-chrome';
const viewport = { width: 390, height: 844 };
const args = ['--no-sandbox', '--use-angle=swiftshader', '--enable-unsafe-swiftshader',
  '--enable-precise-memory-info'];

const require = createRequire(import.meta.url);
const playwright = process.env.PLAYWRIGHT_MODULE || (
  existsSync(join(homedir(), 'shots-tool/node_modules/playwright-core'))
    ? join(homedir(), 'shots-tool/node_modules/playwright-core')
    : 'playwright-core'
);
const { chromium } = require(playwright);

if (!values['skip-build']) {
  execFileSync('heavy', ['flutter', 'build', 'web', `--${mode}`, '--no-web-resources-cdn',
    '--no-web-content-hash', '--no-wasm-dry-run', '--dart-define=RAYNOTES_BENCH=true', '--output', build],
  { stdio: 'inherit' });
}
const server = createServer(serve).listen(0, '127.0.0.1');
await once(server, 'listening');
const url = `http://127.0.0.1:${server.address().port}/`;
const results = [];
let trace;
try {
  for (let run = 1; run <= runs; run++) {
    for (const rate of rates) {
      console.error(`Web ${mode} run ${run}, CPU ${rate}x`);
      results.push({ run, cpuRate: rate, ...await trial(rate) });
    }
  }
  if (values.trace) {
    const rate = Math.max(...rates);
    console.error(`Web profile trace, CPU ${rate}x`);
    trace = { cpuRate: rate, file: values.trace, ...await trial(rate, values.trace) };
  }
  await writeJson(values.output, {
    schema: 1,
    platform: 'web',
    mode,
    recordedAt: new Date().toISOString(),
    machine: { architecture: machine(), kernel: release(), cpu: cpuModel(), node: process.version },
    flutter: JSON.parse(execFileSync('flutter', ['--version', '--machine'], { encoding: 'utf8' })),
    settings: {
      viewport, deviceScaleFactor: 2, browser: version(chrome), args,
      ...(mode === 'debug' && { mobileEmulation: false }),
    },
    results,
    ...(trace && { trace }),
  });
} finally {
  server.closeAllConnections();
  server.close();
}

async function trial(cpuRate, tracePath) {
  const browser = await chromium.launch({ executablePath: chrome, args });
  try {
    const context = await browser.newContext({
      // Flutter's debug keyboard-inset assertion can fire during mobile viewport resizes.
      viewport, deviceScaleFactor: 2, isMobile: mode === 'profile', hasTouch: true, colorScheme: 'light',
      serviceWorkers: 'block',
    });
    const seedPage = await context.newPage();
    const seeded = await readSession(seedPage, 'fixture');
    if (seeded.at(-1).seeded !== true) throw new Error('Fresh browser did not seed the fixture');
    await seedPage.close();

    const page = await context.newPage();
    await page.addInitScript(() => {
      const marks = {};
      globalThis.raynotesBenchStartup = marks;
      const original = performance.mark;
      performance.mark = function (name, options) {
        const entry = original.call(this, name, options);
        if (name.startsWith('raynotes-bench:cold_start:')) {
          marks[name.split(':').at(-1)] = entry.startTime;
          if (name.endsWith(':end')) performance.mark = original;
        }
        return entry;
      };
    });
    const cdp = await context.newCDPSession(page);
    await cdp.send('Emulation.setCPUThrottlingRate', { rate: cpuRate });
    let performance;
    if (tracePath) {
      await cdp.send('Performance.enable');
      await cdp.send('Tracing.start', {
        transferMode: 'ReturnAsStream',
        streamCompression: 'gzip',
        traceConfig: {
          includedCategories: ['devtools.timeline', 'blink.user_timing', 'toplevel', 'v8',
            'gpu', 'disabled-by-default-devtools.timeline',
            'disabled-by-default-v8.cpu_profiler'],
        },
      });
    }
    const events = await readSession(page, 'done');
    if (tracePath) {
      performance = Object.fromEntries((await cdp.send('Performance.getMetrics')).metrics
        .map(({ name, value }) => [name, value]));
      await saveTrace(cdp, tracePath);
    }
    const navigation = await page.evaluate(() => {
      // Dart and Flutter clear the User Timing buffer while profiling.
      const { start, first_frame, end } = globalThis.raynotesBenchStartup;
      return { dartEntryMs: start, firstFrameMs: first_frame, interactiveMs: end };
    });
    if (Object.values(navigation).some(value => !Number.isFinite(value))) {
      throw new Error('Missing startup marks');
    }
    return { navigation, scenarios: validate(events, mode), ...(performance && { performance }) };
  } finally {
    await browser.close();
  }
}

async function readSession(page, endEvent) {
  const events = [];
  let timer;
  const completion = new Promise((resolve, reject) => {
    timer = setTimeout(() => reject(new Error(`Timed out waiting for ${endEvent}`)), 150_000);
    page.on('pageerror', reject);
    page.on('console', message => {
      const line = message.text();
      if (message.type() === 'error') console.error(line);
      try {
        const event = parseLine(line);
        if (!event) return;
        events.push(event);
        if (event.event === 'error') reject(new Error(`${event.message}\n${event.stack}`));
        if (event.event === 'scenario') console.error(`  ${event.scenario}: ${event.frameCount} frames`);
        if (event.event === endEvent) resolve(events);
      } catch (error) {
        reject(error);
      }
    });
  });
  try {
    await Promise.all([page.goto(url, { waitUntil: 'commit' }), completion]);
    return events;
  } finally {
    clearTimeout(timer);
  }
}

async function serve(request, response) {
  const pathname = new URL(request.url, 'http://127.0.0.1').pathname;
  const path = resolve(build, '.' + (pathname === '/' ? '/index.html' : pathname));
  const mime = {
    html: 'text/html', js: 'application/javascript', mjs: 'application/javascript',
    json: 'application/json', wasm: 'application/wasm',
    png: 'image/png', ttf: 'font/ttf', otf: 'font/otf',
  };
  if (!path.startsWith(build + sep) || !(await stat(path).catch(() => null))?.isFile()) {
    response.writeHead(404).end();
    return;
  }
  response.writeHead(200, {
    'content-type': mime[path.split('.').at(-1)] || 'application/octet-stream',
    'cache-control': 'no-store',
  });
  createReadStream(path).on('error', error => response.destroy(error)).pipe(response);
}

async function saveTrace(cdp, file) {
  const completed = new Promise(resolve => cdp.once('Tracing.tracingComplete', resolve));
  await cdp.send('Tracing.end');
  const { stream, dataLossOccurred } = await completed;
  if (dataLossOccurred) throw new Error('CDP trace lost events');
  await mkdir(dirname(file), { recursive: true });
  const output = await open(file, 'w');
  try {
    while (true) {
      const { data, base64Encoded, eof } = await cdp.send('IO.read', { handle: stream });
      if (data) await output.write(Buffer.from(data, base64Encoded ? 'base64' : 'utf8'));
      if (eof) break;
    }
  } finally {
    await output.close();
    await cdp.send('IO.close', { handle: stream });
  }
}

function version(command) {
  return execFileSync(command, ['--version'], { encoding: 'utf8' }).trim();
}

function cpuModel() {
  return execFileSync('lscpu', { encoding: 'utf8' }).match(/^Model name:\s+(.+)$/m)?.[1] ?? null;
}
