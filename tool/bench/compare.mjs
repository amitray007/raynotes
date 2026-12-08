#!/usr/bin/env node
import { readFile } from 'node:fs/promises';
import { scenarioNames } from './results.mjs';

const [beforePath, afterPath, ...extra] = process.argv.slice(2);
if (!beforePath || !afterPath || extra.length) {
  throw new Error('Usage: node tool/bench/compare.mjs BEFORE.json AFTER.json');
}
const [before, after] = await Promise.all([beforePath, afterPath]
  .map(async path => JSON.parse(await readFile(path, 'utf8'))));
for (const field of ['schema', 'platform', 'mode']) {
  if (before[field] !== after[field]) throw new Error(`Results differ in ${field}`);
}
const rateKey = (entry) => entry.cpuRate ?? 'emulator';
const rates = new Set([...before.results, ...after.results].map(rateKey));
for (const rate of rates) {
  const oldRuns = before.results.filter(entry => rateKey(entry) === rate);
  const newRuns = after.results.filter(entry => rateKey(entry) === rate);
  if (!oldRuns.length || !newRuns.length) throw new Error(`Missing paired runs for ${rate}`);
  console.log(`\n${before.platform} ${before.mode} CPU ${rate} (${oldRuns.length} → ${newRuns.length} runs)`);
  const rows = [];
  for (const scenario of scenarioNames) {
    const old = oldRuns.map(run => getScenario(run, scenario));
    const next = newRuns.map(run => getScenario(run, scenario));
    const picks = before.mode === 'debug'
      ? Object.fromEntries([...new Set([...old, ...next].flatMap(row => Object.keys(row.topRebuilds)))]
        .map(type => [type, row => row.topRebuilds[type]]))
      : {
        elapsedMs: row => row.elapsedMs,
        frames: row => row.frameCount,
        buildP90Ms: row => row.buildMs?.p90,
        rasterP90Ms: row => row.rasterMs?.p90,
        totalP90Ms: row => row.totalMs?.p90,
        over16_7Pct: row => row.over16_7Pct,
        over33Pct: row => row.over33Pct,
        memoryMiB: row => {
          const bytes = row.memoryBytes.rss ?? row.memoryBytes.usedJsHeap;
          return bytes === undefined ? null : bytes / 2 ** 20;
        },
      };
    for (const [metric, pick] of Object.entries(picks)) {
      rows.push({ scenario, metric, ...compare(old, next, pick) });
    }
  }
  console.table(rows);
  if (before.mode === 'profile') {
    const runMetrics = before.platform === 'web' ? {
      navigationToDartMs: run => run.navigation.dartEntryMs,
      navigationToFrameMs: run => run.navigation.firstFrameMs,
      navigationToInteractiveMs: run => run.navigation.interactiveMs,
    } : {
      activityTotalMs: run => run.startupMs.TotalTime,
      activityWaitMs: run => run.startupMs.WaitTime,
      finalPssMiB: run => run.endPssKiB / 1024,
    };
    console.table(Object.entries(runMetrics).map(([metric, pick]) => ({
      metric, ...compare(oldRuns, newRuns, pick),
    })));
  }
}

function compare(before, after, pick) {
  const a = summarize(before.map(pick));
  const b = summarize(after.map(pick));
  return {
    before: spread(a),
    after: spread(b),
    delta: a && b ? (b.mean - a.mean).toFixed(2) : '—',
    deltaPct: a?.mean && b ? (100 * (b.mean / a.mean - 1)).toFixed(1) : '—',
  };
}
function getScenario(run, name) {
  const result = run.scenarios.find(row => row.scenario === name);
  if (!result) throw new Error(`Run ${run.run} is missing ${name}`);
  return result;
}
function summarize(values) {
  if (!values.every(Number.isFinite)) return null;
  return {
    mean: values.reduce((sum, v) => sum + v, 0) / values.length,
    min: Math.min(...values),
    max: Math.max(...values),
  };
}
function spread(stats) {
  if (!stats) return '—';
  const { mean, min, max } = stats;
  return `${mean.toFixed(2)} [${min.toFixed(2)}, ${max.toFixed(2)}]`;
}
