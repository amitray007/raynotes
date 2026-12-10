#!/usr/bin/env node
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { cpus, totalmem } from 'node:os';
import { parseArgs } from 'node:util';
import { parseLine, writeJson } from './results.mjs';

const { values } = parseArgs({
  options: {
    base: { type: 'string', default: 'http://127.0.0.1:8081/' },
    candidate: { type: 'string', default: 'http://127.0.0.1:8082/' },
    output: { type: 'string', default: 'build/bench/editor-web.json' },
    runs: { type: 'string', default: '5' },
    dprs: { type: 'string', default: '1,2' },
    smoke: { type: 'boolean' },
  },
});
const viewport = { width: 1920, height: 1080 };
const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || 'playwright-core');
const runs = Number(values.runs);
const dprs = values.dprs.split(',').map(Number);
assert(Number.isSafeInteger(runs) && runs > 0);
assert(dprs.every(dpr => dpr === 1 || dpr === 2));
const results = [];
const sides = values.smoke ? ['base'] : ['base', 'candidate'];
const browser = await chromium.launch({
  executablePath: process.env.CHROME || '/usr/bin/google-chrome',
  args: ['--no-sandbox', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'],
});
try {
  for (const dpr of dprs) {
    for (let run = 0; run <= (values.smoke ? 0 : runs); run++) {
      for (const side of sides) {
        console.error(`DPR ${dpr} ${side} ${run === 0 ? 'warm-up' : run}`);
        const scenarios = await trial(values[side], dpr);
        if (run > 0 || values.smoke) results.push({ dpr, side, run, scenarios });
      }
    }
  }
  await writeJson(values.output, {
    schema: 1,
    browser: browser.version(),
    viewport,
    cpu: cpus()[0].model,
    cores: cpus().length,
    memoryBytes: totalmem(),
    results,
  });
} finally {
  await browser.close();
}

function p90(samples) {
  return samples.toSorted((a, b) => a - b)[Math.ceil(0.9 * samples.length) - 1];
}

async function trial(url, deviceScaleFactor) {
  const context = await browser.newContext({
    viewport, deviceScaleFactor, serviceWorkers: 'block', colorScheme: 'light',
    permissions: ['clipboard-read', 'clipboard-write'],
  });
  try {
    const page = await context.newPage();
    page.on('pageerror', error => console.error(error));
    let fixture;
    page.on('console', message => {
      const event = parseLine(message.text());
      if (event?.event === 'fixture') fixture = event;
      if (message.type() === 'error' || message.text().includes('"event":"error"')) {
        console.error(message.text());
      }
    });
    await page.addInitScript(() => {
      const timing = globalThis.editorTiming = { epoch: null, samples: [], longTasks: [] };
      const capture = event => {
        if (['Alt', 'Control', 'Shift', 'Meta'].includes(event.key)) return;
        if (event.isTrusted && event.type === timing.event && timing.epoch === null) {
          timing.epoch = event.timeStamp;
        }
      };
      for (const event of ['keydown', 'pointerup', 'pointermove']) {
        window.addEventListener(event, capture, true);
      }
      globalThis.raynotesEditorFrame = () => {
        if (timing.epoch === null) return;
        timing.samples.push(performance.now() - timing.epoch);
        timing.epoch = null;
        timing.event = null;
      };
      new PerformanceObserver(list => {
        timing.longTasks.push(...list.getEntries().map(({ startTime, duration }) => [startTime, duration]));
      }).observe({ type: 'longtask' });
    });
    const response = await page.goto(url);
    assert.equal(response.headers()['cross-origin-opener-policy'], 'same-origin');
    assert.equal(response.headers()['cross-origin-embedder-policy'], 'require-corp');
    assert(await page.evaluate(() => crossOriginIsolated));
    await page.waitForFunction(() => typeof globalThis.raynotesEditorBench === 'function', null, { timeout: 40000 });
    assert.equal(fixture?.notes, 2000);
    assert.equal(fixture.seeded, true);
    assert.equal(fixture.mode, 'release');
    assert(await page.evaluate(() => performance.getEntriesByType('resource')
      .some(entry => /\/skwasm[^/]*\.wasm$/.test(entry.name))), 'Skwasm did not load');
    const cdp = await context.newCDPSession(page);
    await cdp.send('Performance.enable', { timeDomain: 'threadTicks' });
    const scenarios = {};
    const windows = new Map();
    const call = (command, argument = '') => page.evaluate(
      ([command, argument]) => globalThis.raynotesEditorBench(command, argument),
      [command, typeof argument === 'string' ? argument : JSON.stringify(argument)],
    );
    const state = async () => JSON.parse(await call('state'));
    const point = async (path, index) => JSON.parse(await call('point', [path, index]));
    const click = async (coords) => page.mouse.click(...coords);
    const key = value => page.keyboard.press(value);
    async function metrics() {
      const { metrics } = await cdp.send('Performance.getMetrics');
      return Object.fromEntries(metrics.map(({ name, value }) => [name, value]));
    }

    async function frame(event, input) {
      const count = await page.evaluate(event => {
        editorTiming.event = event;
        editorTiming.epoch = null;
        return editorTiming.samples.length;
      }, event);
      await input();
      await page.waitForFunction(count => editorTiming.samples.length > count, count, {
        timeout: 20000, polling: 'raf',
      });
    }

    async function measure(name, action) {
      const before = await metrics();
      const started = await page.evaluate(() => {
        editorTiming.samples.length = 0;
        return performance.now();
      });
      try {
        await action();
      } catch (cause) {
        throw new Error(name, { cause });
      }
      const ended = await page.evaluate(() => performance.now());
      const after = await metrics();
      windows.set(name, [started, ended]);
      const { samples, longTasks } = await page.evaluate(() => editorTiming);
      const long = longTasks.filter(([start]) => start >= started && start < ended);
      scenarios[name] = {
        scriptMs: (after.ScriptDuration - before.ScriptDuration) * 1000,
        taskMs: (after.TaskDuration - before.TaskDuration) * 1000,
        layoutMs: (after.LayoutDuration - before.LayoutDuration) * 1000,
        longTasks: long.length,
        longestTaskMs: long.length ? Math.max(...long.map(([, duration]) => duration)) : 0,
        ...(samples.length && { frameP90Ms: p90(samples), samples }),
      };
    }

    for (const [note, name] of [[0, 'short'], [1, 'long_blocks'], [2, 'long_paragraph']]) {
      await call('open', String(note));
      const original = await state();
      const path = [1];
      const index = note === 2 ? 20000 : 32;
      const typed = 'zG7qX9ePwJ2mK6v4';
      const target = await point(path, 8);
      await measure(`${name}_click`, () => frame('pointerup', () => click(target)));
      assert.equal((await state()).selection.end.offset, 8);
      await call('place', [path, index]);

      await measure(`${name}_type`, async () => {
        for (const character of typed) await frame('keydown', () => key(character));
      });
      const edited = original.firstBody.slice(0, index) + typed + original.firstBody.slice(index);
      assert.equal((await state()).firstBody, edited);
      await measure(`${name}_save`, async () => {
        await page.waitForFunction(async ([id, text]) => (
          await raynotesEditorBench('saved', id)
        ).includes(text), [String(note), typed], { polling: 80 });
      });

      await measure(`${name}_arrows`, async () => {
        for (let i = 0; i < 12; i++) await frame('keydown', () => key('ArrowLeft'));
      });
      assert.equal((await state()).selection.end.offset, index + typed.length - 12);

      await measure(`${name}_repeat`, async () => {
        try {
          for (let i = 0; i < 8; i++) await frame('keydown', () => page.keyboard.down('h'));
        } finally {
          await page.keyboard.up('h');
        }
      });
      const repeated = await state();
      const repeatStart = index + typed.length - 12;
      assert.equal(repeated.firstBody, edited.slice(0, repeatStart) + 'h'.repeat(8) + edited.slice(repeatStart));
      await measure(`${name}_enter_backspace`, async () => {
        await frame('keydown', () => key('Enter'));
        await frame('keydown', () => key('Backspace'));
      });
      assert.equal((await state()).firstBody, repeated.firstBody);
      assert.equal((await state()).blocks, original.blocks);

      await measure(`${name}_select_all`, () => frame('keydown', () => key('Control+a')));
      assert.notDeepEqual((await state()).selection.start, (await state()).selection.end);
      if (note === 0) {
        await page.evaluate(() => navigator.clipboard.writeText(''));
        await measure('short_copy', async () => {
          await key('Control+c');
          await page.waitForFunction(async () => (await navigator.clipboard.readText()).includes('Check the route'));
        });
        await call('place', [[1], 0]);
        const paste = 'Clipboard sample ';
        await page.evaluate(value => navigator.clipboard.writeText(value), paste);
        await page.waitForTimeout(550);
        await measure('short_paste', () => frame('keydown', () => key('Control+v')));
        assert.equal((await state()).firstBody, paste + repeated.firstBody);
        await measure('short_undo', () => frame('keydown', () => key('Control+z')));
        assert.equal((await state()).firstBody, repeated.firstBody);

        const start = await point(path, 4);
        const end = await point(path, 27);
        await measure('short_drag', async () => {
          await page.mouse.move(...start);
          await page.mouse.down();
          await frame('pointermove', () => page.mouse.move(...end, { steps: 12 }));
          await page.mouse.up();
        });
        assert.notDeepEqual((await state()).selection.start, (await state()).selection.end);
        await measure('short_bold', () => frame('keydown', () => key('Control+b')));
        assert((await state()).bodyDelta.some(op => op.attributes?.bold === true));

        const todo = await point([2], 0);
        await measure('short_checklist', () => frame('pointerup', () => click([todo[0] - 22, todo[1]])));
        assert.equal((await state()).checklist, true);
        await click(await point([3, 0, 0], 1));
        await measure('short_table_type', () => frame('keydown', () => key('X')));
        assert.equal((await state()).table, 'NXorth');
      }
      await page.waitForTimeout(550);
      await call('close');
    }
    const flutterFrames = JSON.parse(await call('frames'));
    for (const [name, [start, end]] of windows) {
      const durations = flutterFrames.filter(([time]) => start <= time && time < end)
        .map(([, build]) => build);
      if (durations.length) scenarios[name].flutterBuildP90Ms = p90(durations);
    }
    return scenarios;
  } finally {
    await context.close();
  }
}
