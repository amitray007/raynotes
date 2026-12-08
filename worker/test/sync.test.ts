import { describe, expect, it, vi } from 'vitest';
import { handle, SyncWrites, type Env } from '../src/index';
import { R2RecordStore } from '../src/r2_store';
import {
  BadRequest,
  CLOCK_SKEW_MS,
  PAGE_SIZE,
  PROTOCOL_VERSION,
  parsePush,
  pull,
  push,
  WriteConflict,
  type IndexEntry,
  type PullResponse,
  type RecordStore,
  type StoredRecord,
} from '../src/sync';

class MemoryStore implements RecordStore {
  records = new Map<string, StoredRecord>();
  async get(key: string) {
    return this.records.get(key) ?? null;
  }
  async put(record: StoredRecord) {
    this.records.set(record.key, record);
  }
  async index(): Promise<IndexEntry[]> {
    return [...this.records.values()].map(({ key, rev }) => ({ key, rev }));
  }
}

const note = (id: string, updatedAt: number, title = id) => ({
  key: `note/${id}`,
  updatedAt,
  data: { id, title, updatedAt },
});

describe('push', () => {
  it('preserves recoverable folders and their note membership through push and pull', async () => {
    const store = new MemoryStore();
    const records = [
      { key: 'folder/child', updatedAt: 20, data: { id: 'child', parentId: 'root', name: 'Drafts', emoji: '🌱', deletedAt: 19, trashRootId: 'root' } },
      { key: 'note/n', updatedAt: 20, data: { id: 'n', folderId: 'child', deletedAt: 19, trashRootId: 'root' } },
    ];
    await push(store, parsePush({ records }), () => 1);
    expect((await pull(store, '', false)).records).toEqual(records);
  });

  it('stores new records and keeps the newer updatedAt', async () => {
    const store = new MemoryStore();
    await push(store, [note('a', 100, 'first')], () => 1);
    const older = await push(store, [note('a', 50, 'stale')], () => 2);
    expect(older.accepted).toEqual([]);
    expect(older.newer[0]?.data.title).toBe('first');

    const newer = await push(store, [note('a', 200, 'second')], () => 3);
    expect(newer.accepted).toEqual([{ key: 'note/a', updatedAt: 200 }]);
    expect((await store.get('note/a'))?.data.title).toBe('second');
  });

  it('gives every record in one push its own rising revision', async () => {
    const store = new MemoryStore();
    await push(store, [note('a', 1), note('b', 1), note('c', 1)], () => 5);
    const revs = (await store.index()).map((e) => e.rev);
    expect(new Set(revs).size).toBe(3);
  });

  it('never lowers a revision when the clock goes back', async () => {
    const store = new MemoryStore();
    await push(store, [note('a', 1)], () => 1000);
    const first = (await store.get('note/a'))!.rev;
    await push(store, [note('a', 2)], () => 10);
    expect((await store.get('note/a'))!.rev).toBeGreaterThan(first);
  });

  it('acknowledges a replay without rewriting the completed part of a push', async () => {
    const store = new MemoryStore();
    const existing = note('a', 10);
    await push(store, [existing], () => 1);
    const revision = (await store.get(existing.key))!.rev;
    const result = await push(store, [existing, note('b', 20)], () => 2);
    expect(result.accepted).toHaveLength(2);
    expect((await store.get(existing.key))?.rev).toBe(revision);
  });
});

const check = (salt: string, updatedAt: number, previousRevision: string | null) => ({
  key: 'lock/password-check',
  updatedAt,
  data: { previousRevision, previousRevisions: previousRevision ? [previousRevision] : [],
    check: { v: 1, kdf: 'pbkdf2-sha256', iterations: 1, salt, nonce: 'n', data: 'd', mac: 'm' } },
});

const sealed = (id: string, updatedAt: number, passwordRevision: string, mac: string, rotationBase?: string) => ({
  ...note(id, updatedAt),
  data: {
    ...note(id, updatedAt).data,
    lock: { passwordRevision, salt: `salt-${passwordRevision}`, mac, rotationBase },
  },
});

describe('locked writes', () => {
  it('rejects a later plaintext edit unless it removes the current lock', async () => {
    const store = new MemoryStore();
    const locked = sealed('a', 2, 'current', 'seen-mac');
    await push(store, [check('current', 1, null), locked], () => 1);
    const clear = { ...note('a', 100), data: { ...note('a', 100).data, plainText: 'private' } };
    for (const record of [clear, { ...clear, unlockBase: 'old-mac' }]) {
      expect(await push(store, [record], () => 2)).toEqual({
        accepted: [], newer: [locked], rejectedPlaintext: ['note/a'],
      });
      expect((await store.get('note/a'))?.data).toEqual(locked.data);
    }
    expect((await push(store, [{ ...clear, unlockBase: 'seen-mac' }], () => 3)).accepted).toHaveLength(1);
    expect((await store.get('note/a'))?.data).toEqual(clear.data);
    expect((await store.get('note/a'))?.unlockBase).toBeUndefined();
  });

  it('scrubs a purge and requires its current lock as the base', async () => {
    const store = new MemoryStore();
    const locked = sealed('a', 2, 'current', 'mac');
    const purge = { ...note('a', 4), data: { ...note('a', 4).data, purged: true, plainText: 'private' } };
    await push(store, [check('current', 1, null), locked], () => 1);
    expect((await push(store, [purge], () => 2)).rejectedPlaintext).toEqual(['note/a']);
    expect((await push(store, [{ ...purge, unlockBase: 'mac' }], () => 4)).accepted).toHaveLength(1);
    expect((await store.get('note/a'))?.data).toMatchObject({ purged: true, plainText: '', document: {} });
  });

  it('requires each rotation to carry the full revision history through a partial push', async () => {
    const store = new MemoryStore();
    const old = sealed('a', 2, 'old', 'first');
    await push(store, [check('old', 1, null), old], () => 1);
    const next = check('next', 3, 'old');
    await push(store, [next], () => 2);
    expect(await pull(store, '', true, true)).toMatchObject({ records: [old], passwordCheck: next });
    const missingHistory = check('third', 4, 'next');
    expect((await push(store, [missingHistory], () => 3)).rejectedLocks).toEqual([next.key]);
    const third = { ...missingHistory, data: { ...missingHistory.data, previousRevisions: ['next', 'old'] } };
    expect((await push(store, [third], () => 4)).accepted).toHaveLength(1);
    expect(await pull(store, '', true, true)).toMatchObject({ records: [old], passwordCheck: third });
  });

  it('rejects a newer offline setup and its notes after a different setup wins', async () => {
    const store = new MemoryStore();
    const winner = check('winner', 1, null);
    await push(store, [winner, sealed('a', 2, 'winner', 'a')], () => 1);
    const loser = check('other', 99, null);
    const result = await push(store, [sealed('b', 100, 'other', 'b'), loser], () => 2);
    expect(result).toEqual({ accepted: [], newer: [winner], rejectedLocks: [loser.key, 'note/b'] });
    expect(await store.get('note/b')).toBeNull();
  });

  it('rejects a stale reseal of a rotated note even if the stale edit is newer', async () => {
    const store = new MemoryStore();
    await push(store, [check('old', 1, null), sealed('a', 2, 'old', 'first')], () => 1);
    const replacement = sealed('a', 4, 'next', 'rotated', 'first');
    await push(store, [check('next', 3, 'old'), replacement], () => 2);
    const stale = await push(store, [sealed('a', 100, 'old', 'stale')], () => 3);
    expect(stale).toEqual({ accepted: [], newer: [replacement], rejectedLocks: ['note/a'] });
    expect((await store.get('note/a'))?.data).toEqual(replacement.data);
  });

  it('preserves a remote edit made after the device took its rotation snapshot', async () => {
    const store = new MemoryStore();
    const edited = sealed('a', 4, 'old', 'remote edit');
    await push(store, [check('old', 1, null), edited], () => 1);
    const result = await push(store, [
      check('next', 8, 'old'),
      sealed('a', 9, 'next', 'rotated', 'initial edit'),
    ], () => 2);
    expect(result.rejectedLocks).toEqual(['note/a']);
    expect((await store.get('note/a'))?.data).toEqual(edited.data);
  });

  it('lets legacy clients update an existing key and plain notes after a revision is enabled', async () => {
    const store = new MemoryStore();
    await push(store, [check('current', 1, null), sealed('a', 2, 'current', 'initial')], () => 1);
    const legacy = {
      ...note('a', 3),
      data: { ...note('a', 3).data, lock: { salt: 'salt-current', mac: 'legacy edit' } },
    };
    expect((await push(store, [note('plain', 2), legacy], () => 2)).accepted).toHaveLength(2);
    expect((await store.get('note/a'))?.data.lock).toEqual({
      salt: 'salt-current', mac: 'legacy edit', passwordRevision: 'current',
    });
    const oldKey = { ...legacy, updatedAt: 4, data: { ...legacy.data, lock: { salt: 'old' } } };
    expect((await push(store, [oldKey], () => 3)).rejectedLocks).toEqual(['note/a']);
    const oldNewNote = {
      ...note('legacy-new', 5),
      data: { ...note('legacy-new', 5).data, lock: { salt: 'unbound', mac: 'new content' } },
    };
    expect((await push(store, [oldNewNote], () => 4)).accepted).toHaveLength(1);
    expect((await store.get('note/legacy-new'))?.data.lock).toEqual({
      salt: 'unbound', mac: 'new content', passwordRevision: 'unverified-legacy',
    });
  });
});

describe('pull', () => {
  it('pages through every record exactly in order, even with equal times', async () => {
    const store = new MemoryStore();
    const many = Array.from({ length: PAGE_SIZE * 2 + 7 }, (_, i) => note(`n${i}`, i));
    for (let i = 0; i < many.length; i += 200) {
      await push(store, many.slice(i, i + 200), () => 7);
    }
    const seen = new Set<string>();
    let cursor = '';
    let pages = 0;
    for (let more = true; more; pages++) {
      const page = await pull(store, cursor, pages === 0);
      page.records.forEach((r) => seen.add(r.key));
      cursor = page.cursor;
      more = page.hasMore;
      expect(pages).toBeLessThan(10);
    }
    expect(seen.size).toBe(many.length);
  });

  it('returns nothing new after the cursor, and the same cursor back', async () => {
    const store = new MemoryStore();
    await push(store, [note('a', 1)], () => 100);
    const first = await pull(store, '', true);
    const second = await pull(store, first.cursor, false);
    expect(second.records).toEqual([]);
    expect(second.cursor).toBe(first.cursor);
  });

  it('a rewind re-reads the clock-skew window but never moves the cursor back', async () => {
    const store = new MemoryStore();
    await push(store, [note('a', 1)], () => 1_000_000);
    const { cursor } = await pull(store, '', true);
    await push(store, [note('late', 1)], () => 1_000_000 - CLOCK_SKEW_MS / 2);
    const plain = await pull(store, cursor, false);
    expect(plain.records).toEqual([]);
    const rewound = await pull(store, cursor, true);
    expect(rewound.records.map((r) => r.key)).toContain('note/late');
    expect(rewound.cursor).toBe(cursor);
  });
});

describe('parsePush', () => {
  it('rejects malformed bodies and keys', () => {
    expect(() => parsePush(null)).toThrow(BadRequest);
    expect(() => parsePush({ records: [{ key: '../x', updatedAt: 1, data: {} }] })).toThrow(BadRequest);
    expect(() => parsePush({ records: [{ key: 'note/a', updatedAt: '1', data: {} }] })).toThrow(BadRequest);
    expect(parsePush({ records: [note('a', 1)] })).toHaveLength(1);
  });
});

describe('handler', () => {
  const env = { SYNC_TOKEN: 'secret', ALLOWED_ORIGINS: 'https://notes.example' } as Env;
  const call = (path: string, init: RequestInit = {}, token = 'secret') =>
    handle(
      new Request(`https://sync.test${path}`, {
        ...init,
        headers: { authorization: `Bearer ${token}`, origin: 'https://notes.example', ...init.headers },
      }),
      env,
      store,
    );
  let store = new MemoryStore();

  it('rejects a wrong token', async () => {
    store = new MemoryStore();
    expect((await call('/v1/pull', {}, 'nope')).status).toBe(401);
  });

  it('round-trips a push and a pull with CORS headers', async () => {
    store = new MemoryStore();
    const health = await (await call('/v1/health')).json();
    expect(health).toMatchObject({ protocolVersion: PROTOCOL_VERSION });
    const pushed = await call('/v2/push', {
      method: 'POST',
      body: JSON.stringify({ records: [note('a', 5)] }),
      headers: { 'content-type': 'application/json' },
    });
    expect(pushed.status).toBe(200);
    expect(pushed.headers.get('access-control-allow-origin')).toBe('https://notes.example');
    const pulled = (await (await call('/v1/pull?since=&rewind=1')).json()) as PullResponse;
    expect(pulled.protocolVersion).toBe(PROTOCOL_VERSION);
    expect(pulled.records[0]?.key).toBe('note/a');
  });

  it('syncs the password check for new clients without adding records to legacy pulls', async () => {
    store = new MemoryStore();
    const check = (salt: string) => ({
      key: 'lock/password-check',
      updatedAt: 20,
      data: { check: { v: 1, kdf: 'pbkdf2-sha256', iterations: 1, salt, nonce: 'n', data: 'd', mac: 'm' } },
    });
    const put = (records: ReturnType<typeof check>[]) =>
      call('/v1/push', { method: 'POST', body: JSON.stringify({ records }) });

    const current = check('z');
    expect((await put([current])).status).toBe(200);
    const older = await (await put([check('a')])).json();
    expect(older).toMatchObject({ accepted: [], newer: [current] });

    const legacy = await (await call('/v1/pull')).json() as PullResponse;
    expect(legacy.records).toEqual([]);
    expect(legacy.passwordCheck).toBeUndefined();
    const afterCheck = (await store.get(current.key))!.rev + 1;
    const optedIn = await (await call(`/v1/pull?since=${afterCheck}&lock=1`)).json() as PullResponse;
    expect(optedIn.records).toEqual([]);
    expect(optedIn.passwordCheck).toEqual(current);
  });

  it('answers a bad push with 400 and an unknown path with 404', async () => {
    store = new MemoryStore();
    expect((await call('/v1/push', { method: 'POST', body: '{}' })).status).toBe(400);
    expect((await call('/v1/nothing')).status).toBe(404);
  });

  it('answers CORS preflight without a token', async () => {
    const res = await handle(
      new Request('https://sync.test/v1/push', { method: 'OPTIONS', headers: { origin: 'https://notes.example' } }),
      env,
      store,
    );
    expect(res.status).toBe(204);
  });
});

describe('push queue', () => {
  it('resets a stalled writer and gives waiting clients a retry deadline', async () => {
    vi.useFakeTimers();
    try {
      const abort = vi.fn();
      const notes = { get: vi.fn(() => new Promise(() => {})) };
      const env = { NOTES: notes, SYNC_TOKEN: 'secret' } as unknown as Env;
      const writer = new SyncWrites({ abort } as unknown as DurableObjectState, env);
      const request = () => new Request('https://sync.test/v2/push', {
        method: 'POST', headers: { authorization: 'Bearer secret' },
        body: JSON.stringify({ records: [note('a', 5)] }),
      });
      const first = writer.fetch(request());
      const waiting = writer.fetch(request());
      await vi.advanceTimersByTimeAsync(20_000);
      expect(abort).toHaveBeenCalledTimes(1);
      for (const response of await Promise.all([first, waiting])) {
        expect(response.status).toBe(503);
        expect(response.headers.get('retry-after')).toBe('1');
      }
    } finally {
      vi.useRealTimers();
    }
  });

  it('uses the observed R2 version so a late write cannot replace a concurrent lock', async () => {
    const original = { ...note('a', 1), rev: 1000 };
    const put = vi.fn(async () => null);
    const bucket = { put, get: async () => ({ json: async () => original, httpEtag: '"original"' }) };
    const store = new R2RecordStore(bucket as unknown as R2Bucket);
    const base = await store.get('note/a');
    await expect(store.put({ ...note('a', 2), rev: 2000 }, base)).rejects.toThrow(WriteConflict);
    const options = (put.mock.calls as unknown[][])[0]?.[2] as R2PutOptions;
    expect((options.onlyIf as Headers).get('if-match')).toBe('"original"');
  });
});
