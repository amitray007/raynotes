import { describe, expect, it, vi } from 'vitest';
import worker, { handle, SyncWrites, type Env } from '../src/index';
import { R2RecordStore } from '../src/r2_store';
import { rotate } from '../src/rotation';
import {
  BadRequest,
  CLOCK_SKEW_MS,
  PAGE_SIZE,
  PROTOCOL_VERSION,
  parsePush,
  pull,
  push,
  WriteConflict,
  RotationConflict,
  visibleRecord,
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
  async putBatch(writes: Iterable<{ record: StoredRecord }>) {
    for (const { record } of writes) this.records.set(record.key, record);
  }
  async index(): Promise<IndexEntry[]> {
    return [...this.records.values()].map(({ key, rev, staged }) => ({
      key, rev, stagedAttempt: staged?.attempt,
    }));
  }
}

type BucketItem = {
  value: string | Uint8Array;
  httpEtag: string;
  customMetadata?: Record<string, string>;
};

function memoryBucket({
  beforePut,
  afterPut,
}: {
  beforePut?: (key: string, value: BucketItem['value']) => Promise<void>;
  afterPut?: (key: string) => void;
} = {}) {
  const objects = new Map<string, BucketItem>();
  const bucket = {
    get: async (key: string) => {
      const item = objects.get(key);
      if (!item) return null;
      return {
        ...item,
        json: async () => JSON.parse(String(item.value)),
        arrayBuffer: async () => (item.value as Uint8Array).slice().buffer,
      };
    },
    put: async (key: string, value: BucketItem['value'], options?: R2PutOptions) => {
      await beforePut?.(key, value);
      const headers = options?.onlyIf as Headers | undefined;
      const existing = objects.get(key);
      if (headers && (existing ? headers.get('if-match') !== existing.httpEtag :
          headers.get('if-none-match') !== '*')) return null;
      const item = { value, httpEtag: crypto.randomUUID(), customMetadata: options?.customMetadata };
      objects.set(key, item);
      afterPut?.(key);
      return item;
    },
    list: async ({ prefix, cursor, limit = 1000 }: { prefix: string; cursor?: string; limit?: number }) => {
      const keys = [...objects.keys()].sort().filter((key) => key.startsWith(prefix) && key > (cursor ?? ''));
      const page = keys.slice(0, limit);
      return {
        objects: page.map((key) => ({ key, ...objects.get(key)! })),
        truncated: keys.length > limit,
        cursor: page.at(-1),
      };
    },
    delete: async (keys: string[]) => keys.forEach((key) => objects.delete(key)),
  } as unknown as R2Bucket;
  return { bucket, objects };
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
    document: { document: { type: 'page', children: [
      { type: 'heading', data: { level: 1, delta: [{ insert: id }] } },
    ] } },
    preview: '',
    plainText: id,
    tags: [],
    lock: {
      v: 1, kdf: 'pbkdf2-sha256', iterations: 1, nonce: 'nonce', data: 'ciphertext',
      passwordRevision, salt: `salt-${passwordRevision}`, mac,
      ...(rotationBase ? { rotationBase } : {}),
    },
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

  it('publishes the password and every envelope together after the final staged batch', async () => {
    const store = new MemoryStore();
    const current = check('old', 1, null);
    const old = sealed('a', 2, 'old', 'first');
    const other = sealed('b', 3, 'old', 'second');
    await push(store, [current, old, other], () => 1);
    const prior = await pull(store, '', false, true);
    const next = check('next', 4, 'old');
    const request = { attempt: '1'.repeat(32), check: next };
    const a = sealed('a', 5, 'next', 'new-a', 'first');
    const b = sealed('b', 6, 'next', 'new-b', 'second');

    expect((await push(store, [next], () => 2)).rejectedLocks).toEqual([next.key]);
    await rotate(store, { ...request, records: [a] }, () => 2);
    await expect(rotate(store, { ...request, keys: [a.key] }, () => 2)).rejects.toThrow(RotationConflict);
    expect(await pull(store, '', false, true)).toEqual(prior);
    await rotate(store, { ...request, records: [b] }, () => 3);
    const commit = { ...request, keys: [a.key, b.key] };
    await rotate(store, commit, () => 4);
    const visible = await pull(store, prior.cursor, false, true);
    expect(visible).toMatchObject({ passwordCheck: next, records: [a, b] });
    expect((await pull(store, visible.cursor, false)).records).toEqual([]);
    await rotate(store, commit, () => 5);
    expect(await pull(store, prior.cursor, false, true)).toEqual(visible);

    const missingHistory = check('third', 7, 'next');
    await expect(rotate(store, { ...request, check: missingHistory, keys: [] }, () => 6))
      .rejects.toThrow(RotationConflict);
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
    const request = { attempt: '2'.repeat(32), check: check('next', 3, 'old') };
    await rotate(store, { ...request, records: [replacement] }, () => 2);
    await rotate(store, { ...request, keys: [replacement.key] }, () => 2);
    const stale = await push(store, [sealed('a', 100, 'old', 'stale')], () => 3);
    expect(stale).toEqual({ accepted: [], newer: [replacement], rejectedLocks: ['note/a'] });
    expect(visibleRecord(await store.get('note/a'), await store.get('lock/password-check'))?.data)
      .toEqual(replacement.data);
  });

  it('preserves a remote edit made after the device took its rotation snapshot', async () => {
    const store = new MemoryStore();
    const edited = sealed('a', 4, 'old', 'remote edit');
    await push(store, [check('old', 1, null), edited], () => 1);
    await expect(rotate(store, {
      attempt: '3'.repeat(32),
      check: check('next', 8, 'old'),
      records: [sealed('a', 9, 'next', 'rotated', 'initial edit')],
    }, () => 2)).rejects.toThrow(RotationConflict);
    expect((await store.get('note/a'))?.data).toEqual(edited.data);
  });

  it('does not lock newer text again after another device unlocked the note', async () => {
    const store = new MemoryStore();
    await push(store, [check('old', 1, null), sealed('a', 2, 'old', 'first')], () => 1);
    const unlocked = note('a', 4, 'typed after the unlock');
    await push(store, [{ ...unlocked, unlockBase: 'first' }], () => 2);
    const request = { attempt: '4'.repeat(32), check: check('next', 8, 'old') };
    await expect(rotate(store, { ...request, records: [sealed('a', 9, 'next', 'rotated', 'first')] }, () => 3))
      .rejects.toThrow(RotationConflict);
    expect((await store.get('note/a'))?.data).toEqual(unlocked.data);
    // Without a base, the device itself locked the note that the server holds.
    await rotate(store, { ...request, records: [sealed('a', 9, 'next', 'rotated')] }, () => 4);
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

  it('moves the later of two edits with the same time ahead of the first', async () => {
    const store = new MemoryStore();
    await push(store, [note('a', 5, 'phone')], () => 1);
    const { cursor } = await pull(store, '', true);
    expect((await push(store, [note('a', 5, 'laptop')], () => 2)).accepted).toEqual([
      { key: 'note/a', updatedAt: 5 },
    ]);
    const { records } = await pull(store, cursor, false);
    expect(records).toMatchObject([{ updatedAt: 6, data: { updatedAt: 6, title: 'laptop' } }]);
    // The laptop repeats a push whose reply it never saw.
    const repeated = await push(store, [note('a', 5, 'laptop')], () => 3);
    expect(repeated).toMatchObject({ accepted: [], newer: records });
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
        headers: {
          authorization: `Bearer ${token}`,
          origin: 'https://notes.example',
          'x-raynotes-protocol': '4',
          ...init.headers,
        },
      }),
      env,
      store,
    );
  let store = new MemoryStore();

  it('returns legacy plaintext unlock rejections as HTTP failures and leaves ordinary v1 writes working', async () => {
    store = new MemoryStore();
    const locked = sealed('a', 2, 'current', 'seen-mac');
    await push(store, [check('current', 1, null), locked], () => 1);
    const send = (records: unknown[]) => call('/v1/push', {
      method: 'POST', body: JSON.stringify({ records }),
    });
    expect((await send([note('a', 3, 'Clear draft')])).status).toBe(409);
    expect((await store.get('note/a'))?.data.lock).toEqual(locked.data.lock);
    expect((await send([note('regular', 3)])).status).toBe(200);
    expect((await store.get('note/regular'))?.data.title).toBe('regular');
  });

  it('validates an entire mixed v1 batch before any record can change', async () => {
    store = new MemoryStore();
    const locked = sealed('locked', 2, 'current', 'seen-mac');
    const existing = note('existing', 2, 'Previous title');
    await push(store, [check('current', 1, null), locked, existing], () => 1);
    const before = [...store.records.entries()];
    const writes = vi.spyOn(store, 'put');
    const batches = vi.spyOn(store, 'putBatch');
    const send = (path: string, records: unknown[]) => call(path, {
      method: 'POST', body: JSON.stringify({ records }),
    });
    const ordinary = [note('new', 4), note('existing', 4, 'New title')];
    expect((await send('/v1/push', [...ordinary, note('locked', 4, 'Clear draft')])).status).toBe(409);
    expect((await send('/v1/push', [...ordinary, sealed('locked', 4, 'other', 'new-mac')])).status).toBe(409);
    expect(writes).not.toHaveBeenCalled();
    expect(batches).not.toHaveBeenCalled();
    expect([...store.records.entries()]).toEqual(before);

    expect((await send('/v1/push', ordinary)).status).toBe(200);
    expect((await store.get('note/existing'))?.data.title).toBe('New title');
    expect((await store.get('note/new'))?.data.title).toBe('new');
  });

  it('lets the upgraded client drain a mixed queue after a legacy lock conflict', async () => {
    store = new MemoryStore();
    const locked = sealed('a', 2, 'current', 'seen-mac');
    await push(store, [check('current', 1, null), locked], () => 1);
    const ordinary = note('b', 3, 'Unrelated edit');
    const stale = note('a', 4, 'Offline clear draft');
    const send = (path: string) => call(path, { method: 'POST', body: JSON.stringify({
      records: [ordinary, stale],
    }) });
    const legacy = await send('/v1/push');
    expect(legacy.status).toBe(409);
    expect(await legacy.json()).toEqual({ error: 'Update Raynotes to sync these Note Lock changes.' });
    expect(await store.get(ordinary.key)).toBeNull();

    const upgraded = await send('/v2/push');
    expect(upgraded.status).toBe(200);
    expect(await upgraded.json()).toEqual({
      accepted: [{ key: ordinary.key, updatedAt: ordinary.updatedAt }],
      newer: [locked],
      rejectedPlaintext: [stale.key],
    });
    expect((await (await call('/v1/pull')).json() as PullResponse).records).toEqual([locked, ordinary]);
  });

  it('scrubs stored legacy locked and purged rows in pull and conflict replies', async () => {
    store = new MemoryStore();
    const sealedRow = sealed('a', 3, 'current', 'secret-mac');
    const contaminated = {
      ...sealedRow,
      data: {
        ...sealedRow.data, document: { leaked: 'private' },
        preview: 'private', plainText: 'private', tags: ['private'],
      },
    };
    const { lock: _, ...body } = contaminated.data;
    const purged = { ...note('p', 4), data: { ...body, id: 'p', purged: true } };
    await store.put({ ...contaminated, rev: 1 });
    await store.put({ ...purged, rev: 2 });
    const pulled = await (await call('/v1/pull')).json() as PullResponse;
    expect(JSON.stringify(pulled.records)).not.toContain('private');
    expect(pulled.records[0]).toEqual(sealedRow);
    const response = await call('/v2/push', {
      method: 'POST', body: JSON.stringify({ records: [note('a', 4), note('p', 1)] }),
    });
    const conflict = await response.json();
    expect(JSON.stringify(conflict)).not.toContain('private');
    expect(conflict).toMatchObject({ newer: [sealedRow, { data: { purged: true, document: {} } }] });
  });

  it('rejects a wrong token', async () => {
    store = new MemoryStore();
    expect((await call('/v1/pull', {}, 'nope')).status).toBe(401);
  });

  it.each([
    ['GET', '/v1/pull'],
    ['POST', '/v1/push'],
    ['POST', '/v2/push'],
    ['POST', '/v3/rotate'],
  ])('requires protocol 4 on %s %s before calling storage', async (method, path) => {
    const writes = { idFromName: vi.fn() };
    const notes = { get: vi.fn(), list: vi.fn() };
    const bindings = { ...env, NOTES: notes, SYNC_WRITES: writes } as unknown as Env;
    for (const version of [undefined, '3', '5']) {
      const headers = new Headers({ authorization: 'Bearer secret' });
      if (version !== undefined) headers.set('x-raynotes-protocol', version);
      const response = await worker.fetch(new Request(`https://sync.test${path}`, { method, headers }), bindings);
      expect(response.status).toBe(426);
      expect(await response.json()).toEqual({ error: 'Update Raynotes to keep syncing.' });
    }
    expect(writes.idFromName).not.toHaveBeenCalled();
    expect(notes.get).not.toHaveBeenCalled();
    expect(notes.list).not.toHaveBeenCalled();
  });

  it('reports protocol 4 on both public health paths', async () => {
    for (const path of ['/health', '/v1/health']) {
      const response = await worker.fetch(new Request(`https://sync.test${path}`), env);
      expect(response.status).toBe(200);
      expect(await response.json()).toEqual({ ok: true, protocolVersion: 4 });
    }
  });

  it('round-trips a push and a pull with CORS headers', async () => {
    store = new MemoryStore();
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
    expect((await put([check('a')])).status).toBe(409);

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

  it('passes protocol 4 rotation requests to the rotation handler', async () => {
    store = new MemoryStore();
    const response = await call('/v3/rotate', { method: 'POST', body: '{}' });
    expect(response.status).toBe(400);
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
        method: 'POST', headers: { authorization: 'Bearer secret', 'x-raynotes-protocol': '4' },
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

  it('fences an interrupted R2 put before the next request commits or validates a rotation', async () => {
    const original = { ...note('a', 1), rev: 1000 };
    let body = JSON.stringify(original);
    let etag = '"first"';
    let attempt = 0;
    const ledger = new Map<string, unknown>();
    const storage = {
      get: async (key: string) => ledger.get(key),
      put: async (key: string, value: unknown) => ledger.set(key, value),
      delete: async (key: string) => ledger.delete(key),
    } as unknown as DurableObjectStorage;
    let onDispatch!: () => void;
    const dispatched = new Promise<void>((resolve) => { onDispatch = resolve; });
    let onRelease!: () => void;
    const release = new Promise<void>((resolve) => { onRelease = resolve; });
    const bucket = {
      get: async (key: string) => {
        if (key !== 'records/note/a') return null;
        const snapshot = body;
        return { json: async () => JSON.parse(snapshot), httpEtag: etag };
      },
      put: async (_key: string, value: string, options: R2PutOptions) => {
        if (++attempt === 1) {
          onDispatch();
          await release;
        }
        if ((options.onlyIf as Headers).get('if-match') !== etag) return null;
        body = value;
        etag = '"fenced"';
        return { httpEtag: etag };
      },
    } as unknown as R2Bucket;
    const interrupted = new R2RecordStore(bucket, storage);
    const late = interrupted.put({ ...note('a', 2, 'late'), rev: 2000 }, await interrupted.get('note/a'));
    await dispatched;
    const resumed = new R2RecordStore(bucket, storage);
    await resumed.prepareWrite();
    onRelease();
    await expect(late).rejects.toThrow(WriteConflict);
    expect(await resumed.get('note/a')).toMatchObject(original);
    expect(ledger.size).toBe(0);
  });

  it('keeps later revisions invisible while the first push write is pending', async () => {
    let onDispatch!: () => void;
    const dispatched = new Promise<void>((resolve) => { onDispatch = resolve; });
    let onRelease!: () => void;
    const released = new Promise<void>((resolve) => { onRelease = resolve; });
    const { bucket } = memoryBucket({
      beforePut: async (key) => {
        if (key !== 'records/note/a') return;
        onDispatch();
        await released;
      },
    });
    const read = (since: string) => pull(new R2RecordStore(bucket), since, false);
    const records = [note('a', 1), note('b', 1)];
    const writing = push(new R2RecordStore(bucket), records, () => 1);
    await dispatched;
    let cursor: string;
    try {
      const page = await read('');
      expect(page.records).toEqual([]);
      cursor = page.cursor;
    } finally {
      onRelease();
      await writing;
    }
    expect((await read(cursor)).records).toEqual(records);
  });

  it('publishes a legacy batch together and recovers an interrupted R2 stage', async () => {
    let dropStage = false;
    const { bucket: nativeBucket, objects } = memoryBucket({
      beforePut: async (key, value) => {
        if (dropStage && key.endsWith('/note/b')) throw new Error('Stage interrupted');
        if (key === 'legacy-push/marker' && JSON.parse(String(value)).committed) {
          // All stage objects are present, but no reader can see any of them.
          expect((await pull(new R2RecordStore(nativeBucket), '', false)).records).toEqual([]);
        }
      },
    });
    const read = () => pull(new R2RecordStore(nativeBucket), '', false);
    const submit = (store: R2RecordStore) =>
      push(store, [note('a', 2), note('b', 2)], () => 10, { legacy: true });
    const interrupted = new R2RecordStore(nativeBucket);
    await interrupted.prepareWrite();
    dropStage = true;
    await expect(submit(interrupted)).rejects.toThrow('Stage interrupted');
    expect((await read()).records).toEqual([]);

    dropStage = false;
    const writer = new R2RecordStore(nativeBucket);
    await writer.prepareWrite();
    expect([...objects.keys()]).toEqual(['legacy-push/marker']);
    await submit(writer);
    expect(objects.has('records/note/a')).toBe(false);
    expect((await read()).records).toEqual([note('a', 2), note('b', 2)]);

    const resumed = new R2RecordStore(nativeBucket);
    await resumed.prepareWrite();
    expect([...objects.keys()].sort()).toEqual(['legacy-push/marker', 'records/note/a', 'records/note/b']);
    expect((await read()).records).toEqual([note('a', 2), note('b', 2)]);
  });

  it('seals a late stage PUT that lands after writer reset and a newer lock', async () => {
    let onDispatch!: () => void;
    const dispatched = new Promise<void>((resolve) => { onDispatch = resolve; });
    let onRelease!: () => void;
    const released = new Promise<void>((resolve) => { onRelease = resolve; });
    let lateKey: string | undefined;
    const { bucket, objects } = memoryBucket({
      beforePut: async (key) => {
        if (key.startsWith('legacy-push/') && key.endsWith('/note/a')) {
          lateKey = key;
          onDispatch();
          await released;
        }
      },
      afterPut: (key) => {
        // R2 completes the write, but the reset caller never receives its result.
        if (key === lateKey) throw new Error('Writer reset');
      },
    });
    await push(new R2RecordStore(bucket), [note('a', 1)], () => 1);
    const stopped = new R2RecordStore(bucket);
    await stopped.prepareWrite();
    const pending = push(stopped, [
      note('a', 2, 'Private offline body'), note('b', 2, 'Other edit'),
    ], () => 2, { legacy: true });
    const reset = expect(pending).rejects.toThrow('Writer reset');
    await dispatched;
    expect(String(objects.get('legacy-push/marker')?.value)).not.toContain('sealKey');

    const resumed = new R2RecordStore(bucket);
    await resumed.prepareWrite();
    const locked = sealed('a', 3, 'current', 'new-mac');
    await push(resumed, [check('current', 3, null), locked], () => 3);
    onRelease();
    await reset;

    const orphan = objects.get(lateKey!);
    expect(orphan?.value).toBeInstanceOf(Uint8Array);
    expect(new TextDecoder().decode(orphan!.value as Uint8Array)).not.toContain('Private offline body');
    expect(String(objects.get('legacy-push/marker')?.value)).not.toContain('sealKey');
    expect((await pull(new R2RecordStore(bucket), '', false)).records).toEqual([locked]);
  });

  it('scrubs locked R2 bodies on read, unchanged push, and paged maintenance', async () => {
    const { bucket, objects } = memoryBucket();
    const seed = async (id: string, rev: number, staged = false) => {
      const valid = sealed(id, 20, 'current', 'valid-mac');
      const dirty = { ...valid, data: { ...valid.data, preview: 'Private old note body',
        document: { old: 'Private old note body' }, plainText: 'Private old note body', tags: ['secret'],
      } };
      const row = { ...dirty, rev, ...(staged && { staged: { attempt: 'rotate', record: dirty } }) };
      await bucket.put('records/' + valid.key, JSON.stringify(row), { customMetadata: { rev: String(rev) } });
      return valid;
    };
    const first = await seed('first', 10);
    expect((await pull(new R2RecordStore(bucket), '', false)).records).toEqual([first]);
    expect(String(objects.get('records/note/first')?.value)).not.toContain('Private old note body');

    const replay = await seed('replay', 20);
    const writer = new R2RecordStore(bucket);
    await writer.prepareWrite();
    expect((await push(writer, [check('current', 1, null), replay], () => 10)).accepted)
      .toContainEqual({ key: replay.key, updatedAt: replay.updatedAt });
    expect(String(objects.get('records/note/replay')?.value)).not.toContain('Private old note body');

    const tombstone = { ...note('purged', 20), data: { purged: true, plainText: 'Removed body' } };
    await push(writer, [tombstone], () => 11);
    const tombstoneTag = objects.get('records/note/purged')?.httpEtag;

    const stored = await seed('z-staged', 1, true);
    for (let i = 0; i < 16; i++) await seed('batch-' + i, 2 + i);
    const unlocked = { ...note('untouched', 3, 'Clear note'), rev: 30 };
    await bucket.put('records/note/untouched', JSON.stringify(unlocked), { customMetadata: { rev: '30' } });
    await bucket.put('legacy-push/old/note/plain', JSON.stringify(note('plain', 1, 'Orphan body')));

    const env = { SYNC_TOKEN: 'secret' } as Env;
    const scrub = (token: string, cursor = '') => handle(
      new Request('https://sync.test/v3/maintenance/scrub-locked?' + new URLSearchParams({ cursor }), {
        method: 'POST', headers: { authorization: `Bearer ${token}` },
      }), env, new R2RecordStore(bucket),
    );
    expect((await scrub('invalid')).status).toBe(401);
    expect(String(objects.get('records/note/z-staged')?.value)).toContain('Private old note body');
    expect((await scrub('secret', 'bad')).status).toBe(400);
    async function sweep() {
      let cursor: string | null = '';
      let rewritten = 0;
      let removedStages = 0;
      let pages = 0;
      while (cursor !== null && pages++ < 5) {
        const response = await scrub('secret', cursor);
        expect(response.status).toBe(200);
        const page = await response.json() as { rewritten: number; removedStages: number; cursor: string | null };
        rewritten += page.rewritten;
        removedStages += page.removedStages;
        cursor = page.cursor;
      }
      expect(cursor).toBeNull();
      return { pages, rewritten, removedStages };
    }
    expect(await sweep()).toEqual({ pages: 3, rewritten: 17, removedStages: 1 });
    const row = objects.get('records/note/z-staged')!;
    expect(JSON.parse(String(row.value))).toMatchObject({
      ...stored, rev: 1, staged: { attempt: 'rotate', record: stored },
    });
    expect(row.customMetadata).toEqual({ rev: '1', lockRevision: 'current', stagedAttempt: 'rotate' });
    expect(String(row.value)).not.toContain('Private old note body');
    expect(JSON.parse(String(objects.get('records/note/untouched')?.value))).toEqual(unlocked);
    expect(await sweep()).toEqual({ pages: 3, rewritten: 0, removedStages: 0 });
    expect(objects.get('records/note/purged')?.httpEtag).toBe(tombstoneTag);
  });

  it('gives later revisions to later writes when the clock steps back', async () => {
    const ledger = new Map<string, unknown>();
    const storage = {
      get: async (key: string) => ledger.get(key),
      put: async (key: string, value: unknown) => ledger.set(key, value),
      delete: async (key: string) => ledger.delete(key),
    } as unknown as DurableObjectStorage;
    const { bucket } = memoryBucket();
    // This record is from a Worker version that did not keep its last revision.
    await push(new R2RecordStore(bucket), [note('a', 1)], () => 9000);
    const store = new R2RecordStore(bucket, storage);
    const { cursor } = await pull(store, '', false);
    await push(store, [note('b', 1), note('c', 1)], () => 1000);
    const next = await pull(store, cursor, false);
    expect(next.records.map(({ key }) => key)).toEqual(['note/b', 'note/c']);
    const change = check('first', 2, null);
    await rotate(store, { attempt: '5'.repeat(32), check: change, keys: [] }, () => 1000);
    await push(store, [note('d', 1)], () => 1000);
    expect((await pull(store, next.cursor, false)).records.map(({ key }) => key)).toEqual(['note/d']);
    expect((await store.get('note/d'))!.rev).toBeGreaterThan((await store.get(change.key))!.rev);
  });

  it('uses the observed R2 version so a late write cannot replace a concurrent lock', async () => {
    const original = { ...note('a', 1), rev: 1000 };
    const put = vi.fn(async () => null);
    const bucket = {
      put,
      get: async (key: string) =>
        key === 'records/note/a' ? { json: async () => original, httpEtag: '"original"' } : null,
    };
    const store = new R2RecordStore(bucket as unknown as R2Bucket);
    const base = await store.get('note/a');
    await expect(store.put({ ...note('a', 2), rev: 2000 }, base)).rejects.toThrow(WriteConflict);
    const options = (put.mock.calls as unknown[][])[0]?.[2] as R2PutOptions;
    expect((options.onlyIf as Headers).get('if-match')).toBe('"original"');
  });
});
