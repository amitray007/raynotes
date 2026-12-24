/**
 * Raw sync requests in any order, two at a time, with a writer that can die at any R2 call.
 * It checks the promises that the Worker makes to every client. The app's own sync engine is
 * tested in `test/integration/sync_simulation_test.dart`.
 *
 *   npm run test:sim
 */
import { assert, choice, host, knownBug, test, type Choice } from '@anomaly/tear/mbt';
import { R2RecordStore } from '../../src/r2_store';
import { CLOCK_SKEW_MS, pull, type SyncRecord } from '../../src/sync';
import type { CrashMode } from './platform';
import { SimulatedApp, type Reply } from './simulated_app';

const CHECK = 'lock/password-check';
const NOTES = ['note/a', 'note/b', 'note/c'];
const KEYS = [...NOTES, 'folder/f'];
const READERS = ['phone', 'laptop'];
const SECRET = 'clear-text-of-';

type Request = { path: '/v2/push' | '/v3/rotate'; body: any };
type Act =
  | { op: 'send'; request: Request }
  | { op: 'repeat'; index: number }
  | { op: 'read'; reader: string }
  | { op: 'crash'; at: number; mode: CrashMode }
  | { op: 'evict' }
  | { op: 'land' };

/** What tells two versions of a record apart. */
type Version = { at: number; id: string };
type Visible = Version & { mac?: string; revision?: string; purged: boolean };
type Snapshot = {
  visible: Record<string, Visible>;
  password?: { salt: string; history: string[]; at: number };
  unseen: string[];
  leaks: string[];
};
type State = {
  n: number;
  requests: { request: Request; settled: boolean }[];
  sentIds: Record<string, string[]>;
  /** Requests that named the lock they remove. */
  unlocks: { key: string; at: number; base: string }[];
  accepted: Record<string, Version[]>;
  rotation?: { attempt: string; salt: string; body: any; notes: SyncRecord[] };
  /** Set when the whole round only repeated requests that had already succeeded. */
  onlyRepeats: boolean;
  crashed: boolean;
  before?: Snapshot;
  step: number;
  /** The value of `n` when tear drew this round. */
  drawnAt: number;
};

const versionId = (record: SyncRecord): string => {
  const { lock, title, name, check } = record.data as Record<string, any>;
  if (record.data.purged === true) return 'purged';
  return (lock ?? check)?.mac ?? title ?? name;
};

const visibleVersion = (record: SyncRecord): Visible => {
  const lock = record.data.lock as Record<string, string> | undefined;
  return {
    at: record.updatedAt, id: versionId(record), purged: record.data.purged === true,
    ...(lock ? { mac: lock.mac, revision: lock.passwordRevision } : {}),
  };
};

const seenKey = (record: SyncRecord) => `${record.key}@${record.updatedAt}:${versionId(record)}`;

type Reader = { cursor: string; seen: Set<string> };
type Page = { records: SyncRecord[]; cursor: string; hasMore: boolean };

/** Reads to the last page as the client does: a rewind on the first page only. */
async function readAll(cursor: string, fetchPage: (cursor: string, rewind: boolean) => Promise<Page | null>) {
  const records: SyncRecord[] = [];
  for (let first = true; ; first = false) {
    const page = await fetchPage(cursor, first);
    if (!page) return { records, cursor, complete: false };
    records.push(...page.records);
    cursor = page.cursor;
    if (!page.hasMore) return { records, cursor, complete: true };
  }
}

class App extends SimulatedApp {
  readonly readers = new Map<string, Reader>(READERS.map((name) => [name, { cursor: '', seen: new Set() }]));

  async read(name: string): Promise<Reply> {
    const reader = this.readers.get(name)!;
    let last = 200;
    const result = await readAll(reader.cursor, async (cursor, rewind) => {
      const { status, body } = await this.send(
        'GET', `/v1/pull?lock=1&since=${encodeURIComponent(cursor)}${rewind ? '&rewind=1' : ''}`);
      last = status;
      return status === 200 ? body : null;
    });
    for (const record of result.records) reader.seen.add(seenKey(record));
    // The client saves its cursor only after the last page.
    if (result.complete) reader.cursor = result.cursor;
    return { status: last, body: null };
  }

  async snapshot(): Promise<Snapshot> {
    const store = () => new R2RecordStore(this.cloud.directBucket());
    const leaks = [...this.cloud.objects.keys()].filter((path) => {
      const text = this.cloud.text(path)!;
      if (!path.startsWith('records/note/') || !text.includes(SECRET)) return false;
      const { data, staged } = JSON.parse(text);
      return (data.lock && JSON.stringify(data).includes(SECRET)) || JSON.stringify(staged ?? '').includes(SECRET);
    });
    let password: Snapshot['password'];
    const direct = (cursor: string, rewind: boolean) => pull(store(), cursor, rewind, true);
    const all = await readAll('', async (cursor, rewind) => {
      const page = await direct(cursor, rewind);
      const check = page.passwordCheck;
      if (check) {
        const { check: envelope, previousRevisions } = check.data as any;
        password = { salt: envelope.salt, history: previousRevisions ?? [], at: check.updatedAt };
      }
      return page;
    });
    const unseen: string[] = [];
    for (const [name, reader] of this.readers) {
      const next = await readAll(reader.cursor, direct);
      const seen = new Set([...reader.seen, ...next.records.map(seenKey)]);
      for (const record of all.records) if (!seen.has(seenKey(record))) unseen.push(`${name} ${seenKey(record)}`);
    }
    return {
      visible: Object.fromEntries(all.records.map((record) => [record.key, visibleVersion(record)])),
      password, unseen, leaks,
    };
  }
}

const sync = host<App, Act, Reply, Snapshot>({
  open: () => new App(),
  scheduler: (app) => app.sched,
  observe: (app) => app.snapshot(),
  act: (app, action) => app.sched.run(async () => {
    // Slow enough for a cursor to leave the window that a rewind reads again.
    app.moveClock(CLOCK_SKEW_MS * 0.6);
    switch (action.op) {
      case 'send': return app.post(action.request.path, action.request.body);
      case 'read': return app.read(action.reader);
      case 'crash': app.cloud.crashOn(action); break;
      case 'evict': app.cloud.resetWriter(); break;
      case 'land': app.cloud.landLateWrites(); break;
      case 'repeat': throw new Error('The test replaces a repeat with the request it repeats.');
    }
    return { status: 0, body: null };
  }),
});

/** Crash points have weight 1 each, so that all of them together stay rarer than a write. */
const pick = (action: Act, weight = 1) => choice<Act>(action, weight * 3);

const envelope = (n: number, salt: string, extra: object = {}) => ({
  v: 1, kdf: 'pbkdf2-sha256', iterations: 1, salt, nonce: 'nonce', data: 'sealed', mac: `mac${n}`, ...extra,
});

const note = (key: string, at: number, n: number, extra: object = {}, unlockBase?: string): SyncRecord => ({
  key, updatedAt: at, ...(unlockBase ? { unlockBase } : {}),
  data: {
    id: key.slice(5), title: `t${n}`, updatedAt: at, preview: `${SECRET}${n}`,
    document: { body: `${SECRET}${n}` }, plainText: `${SECRET}${n}`, tags: [], ...extra,
  },
});

const folder = (at: number, n: number): SyncRecord => (
  { key: 'folder/f', updatedAt: at, data: { id: 'f', name: `t${n}`, updatedAt: at } });

const pushOf = (...records: SyncRecord[]): Act => ({ op: 'send', request: { path: '/v2/push', body: { records } } });

const freshTime = (n: number) => 100 + 10 * n;
const attemptId = (n: number) => n.toString(16).padStart(32, '0');

/** Both actions of a round are drawn before either runs, so the second needs its own edit time. */
function restamp(request: Request, from: number, to: number): Request {
  return JSON.parse(JSON.stringify(request), (key, value) => key === 'updatedAt' && value === from ? to : value);
}

function writes(state: State, snapshot: Snapshot, equalTimes: boolean): Choice<Act>[] {
  const { n } = state;
  const fresh = freshTime(n);
  const { visible, password } = snapshot;
  const choices: Choice<Act>[] = [
    pick(pushOf(folder(fresh, n))),
    pick(pushOf(...NOTES.map((key, i) => note(key, fresh, n * 10 + i))), 2),
  ];
  for (const key of NOTES) {
    const current = visible[key];
    choices.push(pick(pushOf(note(key, fresh, n)), 2));
    choices.push(pick(pushOf(note(key, fresh, n, { purged: true }, current?.mac))));
    if (!current) continue;
    choices.push(pick(pushOf(note(key, current.at - 1, n))));
    if (equalTimes) choices.push(pick(pushOf(note(key, current.at, n))));
    if (current.mac) choices.push(pick(pushOf(note(key, fresh, n, {}, current.mac)), 2));
    if (password) {
      const lock = envelope(n, `salt-${n}`, { passwordRevision: password.salt });
      choices.push(pick(pushOf(note(key, fresh, n, { lock })), 2));
      const [old] = password.history;
      if (old) choices.push(pick(pushOf(note(key, fresh, n, { lock: { ...lock, passwordRevision: old } }))));
    }
  }
  const nextCheck = {
    key: CHECK, updatedAt: fresh,
    data: {
      check: envelope(n, `password-${n}`), updatedAt: fresh, previousRevision: password?.salt ?? null,
      ...(password ? { previousRevisions: [...password.history, password.salt] } : {}),
    },
  };
  if (!password) choices.push(pick(pushOf(nextCheck), 3));
  if (password && !state.rotation) {
    const records = Object.entries(visible).filter(([, version]) => version.mac).map(([key, version], i) =>
      note(key, fresh, n * 10 + i, {
        lock: envelope(n * 10 + i, `resealed-${n}-${i}`, {
          passwordRevision: `password-${n}`, rotationBase: version.mac,
        }),
      }));
    choices.push(pick({
      op: 'send', request: {
        path: '/v3/rotate',
        body: { attempt: attemptId(n), check: nextCheck, records },
      },
    }, 3));
  }
  if (state.rotation) {
    const { attempt, body, notes } = state.rotation;
    choices.push(pick({
      op: 'send', request: {
        path: '/v3/rotate', body: { attempt, check: body.check, keys: notes.map(({ key }) => key) },
      },
    }, 4));
  }
  return choices;
}

const crashes = [1, 2, 4, 5, 7].flatMap((at) =>
  (['before', 'after', 'late'] as const).map((mode) => choice<Act>({ op: 'crash', at, mode })));

const recordsOf = ({ body }: Request): SyncRecord[] => body.records ?? [];

const model = (id: string, equalTimes: boolean) => test<Act, State, { sync: typeof sync }>({
  id,
  description: `Sync requests, repeats and crashes${equalTimes ? ', with equal edit times' : ''}`,
  maxSteps: 24,
  concurrency: 2,
  hosts: { sync },
  state: () => ({
    n: 1, requests: [], sentIds: {}, unlocks: [], accepted: {}, onlyRepeats: false, crashed: false, step: 0, drawnAt: 0,
  }),

  choices(w): Choice<Act>[] {
    const snapshot = w.snapshots.sync;
    const cloud = w.apps.sync.cloud;
    return [
      ...writes(w.state as State, snapshot, equalTimes),
      ...w.state.requests.slice(-6).map((_, i, recent) =>
        pick({ op: 'repeat', index: w.state.requests.length - recent.length + i })),
      ...READERS.map((reader) => pick({ op: 'read', reader }, 2)),
      ...(cloud.crashArmed ? [] : crashes),
      pick({ op: 'evict' }),
      ...(cloud.lateWriteCount ? [pick({ op: 'land' }, 6)] : []),
    ];
  },

  act(w, action) {
    const { state } = w;
    if (state.step !== w.step) {
      state.step = w.step;
      state.drawnAt = state.n;
      state.before = w.snapshots.sync;
      state.onlyRepeats = true;
    }
    const n = state.n++;
    if (action.op === 'crash') state.crashed = true;
    if (action.op === 'repeat') {
      const { request, settled } = state.requests[action.index]!;
      if (!settled) state.onlyRepeats = false;
      w.hosts.sync.send({ op: 'send', request });
      return;
    }
    if (action.op !== 'read' && action.op !== 'evict') state.onlyRepeats = false;
    if (action.op === 'send') {
      const request = restamp(action.request, freshTime(state.drawnAt), freshTime(n));
      // The client makes a new attempt ID each time it stages a rotation.
      if (request.path === '/v3/rotate' && request.body.records) request.body.attempt = attemptId(n);
      state.requests.push({ request, settled: false });
      for (const record of recordsOf(request)) {
        (state.sentIds[record.key] ??= []).push(versionId(record));
        if (record.unlockBase) {
          state.unlocks.push({ key: record.key, at: record.updatedAt, base: record.unlockBase });
        }
      }
      if (request.path === '/v3/rotate' && request.body.records) {
        state.rotation = {
          attempt: request.body.attempt, salt: request.body.check.data.check.salt,
          body: request.body, notes: request.body.records,
        };
      }
      w.hosts.sync.send({ op: 'send', request });
      return;
    }
    w.hosts.sync.send(action);
  },

  reply(w, sent, reply) {
    const { state } = w;
    const action = sent.action as Act;
    const { status, body } = reply as Reply;
    if (action.op === 'read') {
      assert([200, 503].includes(status), 'known-status', `pull answered ${status}`);
    }
    if (action.op !== 'send') return;
    const { request } = action;
    assert([200, 409, 503].includes(status), 'known-status', `${request.path} answered ${status}`);
    // A record keeps its place in the list, so a repeat settles the first copy too.
    const settle = () => {
      for (const entry of state.requests) {
        if (JSON.stringify(entry.request) === JSON.stringify(request)) entry.settled = true;
      }
    };
    const accept = (record: SyncRecord) => {
      if (record.key === CHECK) return;
      (state.accepted[record.key] ??= []).push({ at: record.updatedAt, id: versionId(record) });
    };
    if (request.path === '/v3/rotate') {
      if (status === 503) return;
      const commits = request.body.keys !== undefined;
      if (status === 200) settle();
      if (commits && status === 200 && state.rotation?.attempt === request.body.attempt) {
        state.rotation!.notes.forEach(accept);
      }
      if (commits || status === 409) state.rotation = undefined;
      return;
    }
    if (status !== 200) return;
    const accepted = new Set((body.accepted as { key: string }[]).map(({ key }) => key));
    const records = recordsOf(request);
    records.filter(({ key }) => accepted.has(key)).forEach(accept);
    if (accepted.size === records.length) settle();
  },

  check(w) {
    const snapshot = w.snapshots.sync;
    const { state } = w;
    if (!snapshot) return;
    for (const [key, versions] of Object.entries(state.accepted)) {
      const newest = Math.max(...versions.map(({ at }) => at));
      const visible = snapshot.visible[key];
      assert(visible && visible.at >= newest, 'accepted-edit-kept',
        `${key} was accepted at ${newest} but the server shows ${visible?.at}`);
      const winners = new Set(versions.filter(({ at }) => at === newest).map(({ id }) => id));
      const replaced = visible.at === newest && !winners.has(visible.id);
      if (equalTimes && (winners.size > 1 || replaced)) knownBug('equal-time-edit-replaces-accepted-edit');
      assert(!replaced, 'accepted-content-kept',
        `${key}@${newest} shows ${visible.id}, accepted ${[...winners]}`);
    }
    for (const [key, version] of Object.entries(snapshot.visible)) {
      assert(state.sentIds[key]?.includes(version.id), 'content-was-sent', `${key} ${version.id}`);
      if (version.mac) {
        assert(version.revision === snapshot.password?.salt, 'one-password',
          `${key} needs ${version.revision}, the server password is ${snapshot.password?.salt}`);
      }
      const before = state.before?.visible[key];
      if (before?.mac && !version.mac) {
        // An edit that follows an unlock or a delete in the same round may be clear.
        const removed = state.unlocks.some(
          (unlock) => unlock.key === key && unlock.at > before.at && unlock.base === before.mac);
        assert(removed, 'lock-kept', `${key} lost its lock to a clear edit`);
      }
    }
    assert(!snapshot.unseen.length, 'readers-catch-up', snapshot.unseen.join(', '));
    assert(!snapshot.leaks.length, 'locked-text-scrubbed', snapshot.leaks.join(', '));
    if (state.onlyRepeats && state.before) {
      const fields = ({ visible, password }: Snapshot) => JSON.stringify([visible, password]);
      const same = (a: Snapshot, b: Snapshot) => {
        const sorted = (s: Snapshot) => JSON.parse(fields(s));
        const [av, ap] = sorted(a);
        const [bv, bp] = sorted(b);
        const keys = [...new Set([...Object.keys(av), ...Object.keys(bv)])];
        return JSON.stringify(ap) === JSON.stringify(bp) &&
          keys.every((key) => JSON.stringify(av[key]) === JSON.stringify(bv[key]));
      };
      assert(same(state.before as Snapshot, snapshot), 'repeat-changes-nothing',
        `${fields(state.before as Snapshot)} became ${fields(snapshot)}`);
    }
    if (snapshot.password) w.collect('password set');
    if (snapshot.password?.history.length) w.collect('password changed');
    if (Object.values(snapshot.visible).some(({ mac }) => mac)) w.collect('locked note');
    if (state.crashed) w.collect('writer crash armed');
  },
  cover: { 'password set': 20, 'password changed': 5, 'locked note': 10, 'writer crash armed': 5 },
});

export default model('sync-worker', false);

/** Kept apart because a known bug ends the run that hits it. */
export const equalTimes = model('sync-worker-equal-times', true);
