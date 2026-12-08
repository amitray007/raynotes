import { mkdir, writeFile } from 'node:fs/promises';
import { dirname } from 'node:path';

export const prefix = 'RAYNOTES_BENCH ';
export const scenarioNames = [
  'cold_start_first_frame',
  'cold_start_interactive',
  'folders_list_push_pop',
  'note_list_fling',
  'note_list_more',
  'note_context_menu',
  'open_long_note',
  'type_long_note',
  'editor_more',
  'editor_share',
  'search_typing',
  'settings_popup',
  'glass_dialog',
  'settings_scroll',
];

export function parseLine(line) {
  const begin = line.indexOf(prefix);
  return begin === -1 ? undefined : JSON.parse(line.slice(begin + prefix.length));
}

export function validate(events, mode) {
  const fixture = events.find(({ event }) => event === 'fixture');
  if (fixture?.seeded !== false || fixture.mode !== mode) {
    throw new Error(`Expected a prepared ${mode} fixture, got ${JSON.stringify(fixture)}`);
  }
  if (!events.some(({ event }) => event === 'done')) throw new Error('Benchmark did not finish');
  const scenarios = events.filter(({ event }) => event === 'scenario');
  if (scenarios.map(({ scenario }) => scenario).join() !== scenarioNames.join()) {
    throw new Error(`Unexpected scenario list: ${scenarios.map(({ scenario }) => scenario).join(', ')}`);
  }
  for (const result of scenarios) {
    if (mode === 'profile' && result.frameCount === 0) {
      throw new Error(`${result.scenario} did not report frame timings`);
    }
    if (mode === 'debug' && !result.topRebuilds) {
      throw new Error(`${result.scenario} did not report rebuild counts`);
    }
  }
  if (mode === 'debug' && !scenarios.some(row => Object.keys(row.topRebuilds).length > 0)) {
    throw new Error('Benchmark did not count any widget rebuilds');
  }
  return scenarios;
}

export async function writeJson(path, data) {
  await mkdir(dirname(path), { recursive: true });
  await writeFile(path, JSON.stringify(data, null, 2) + '\n');
}
