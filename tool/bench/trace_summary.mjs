#!/usr/bin/env node
import { readFile } from 'node:fs/promises';
import { gunzipSync } from 'node:zlib';
import { writeJson } from './results.mjs';

const [input, output] = process.argv.slice(2);
if (!input || !output) {
  throw new Error('Usage: node tool/bench/trace_summary.mjs INPUT.trace.json.gz OUTPUT.json');
}
const file = await readFile(input);
const { traceEvents } = JSON.parse(input.endsWith('.gz') ? gunzipSync(file) : file);
const ranges = new Map();
for (const event of traceEvents) {
  const marker = event.name?.match(/^raynotes-bench:([^:]+):(start|end)$/);
  if (!marker) continue;
  const [, scenario, boundary] = marker;
  const range = ranges.get(scenario) ?? {};
  range[boundary] = event.ts;
  ranges.set(scenario, range);
}
if (!ranges.size) throw new Error('No Raynotes scenario marks in CDP trace');

const profiles = cpuProfiles(traceEvents);
const scenarios = {};
for (const [name, range] of ranges) {
  const { start, end } = range;
  if (!start || !end || end <= start) throw new Error(`Incomplete CDP marks for ${name}`);
  const mainEvents = new Map();
  for (const event of traceEvents) {
    if (!event.dur || event.ts > end || event.ts + event.dur < start) continue;
    const overlap = Math.min(end, event.ts + event.dur) - Math.max(start, event.ts);
    const stats = mainEvents.get(event.name) ?? { us: 0, count: 0, maxUs: 0 };
    stats.us += overlap;
    stats.count++;
    stats.maxUs = Math.max(stats.maxUs, overlap);
    mainEvents.set(event.name, stats);
  }
  const functions = new Map();
  for (const { timestamp, frame, duration } of profiles) {
    if (timestamp < start || timestamp > end || !frame?.url?.includes('/main.dart')) continue;
    const key = frame.functionName || '(anonymous)';
    const data = functions.get(key) ?? { frame, us: 0, count: 0 };
    data.us += duration;
    data.count++;
    functions.set(key, data);
  }
  scenarios[name] = {
    elapsedMs: (end - start) / 1000,
    events: [...mainEvents].sort((a, b) => b[1].us - a[1].us).slice(0, 40)
      .map(([event, { us, count, maxUs }]) => ({ event, totalMs: us / 1000, count, maxMs: maxUs / 1000 })),
    dartJsLeafSamples: [...functions].sort((a, b) => b[1].us - a[1].us).slice(0, 30)
      .map(([functionName, { frame, us, count }]) => ({
        functionName, line: frame.lineNumber + 1, totalMs: us / 1000, count,
      })),
  };
}
await writeJson(output, { schema: 1, traceEventCount: traceEvents.length, scenarios });

function cpuProfiles(events) {
  const profiles = new Map();
  const samples = [];
  for (const event of events) {
    if (event.name !== 'Profile' && event.name !== 'ProfileChunk') continue;
    const key = `${event.pid}:${event.tid}:${event.id ?? event.id2?.local}`;
    const data = event.args?.data;
    if (!data) continue;
    const profile = profiles.get(key) ?? { timestamp: event.ts, frames: new Map() };
    profiles.set(key, profile);
    if (event.name === 'Profile') profile.timestamp = data.startTime ?? event.ts;
    for (const node of data.cpuProfile?.nodes ?? []) profile.frames.set(node.id, node.callFrame);
    for (const [i, id] of (data.cpuProfile?.samples ?? []).entries()) {
      const duration = data.timeDeltas?.[i] ?? 0;
      profile.timestamp += duration;
      samples.push({ timestamp: profile.timestamp, frame: profile.frames.get(id), duration });
    }
  }
  return samples;
}
