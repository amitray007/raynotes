/**
 * Sync rules, independent of storage so they can be tested without R2.
 *
 * Each record is stored once under its sync key. The newer
 * client `updatedAt` wins; at equal times the later push wins and moves one
 * millisecond ahead, so that every device takes it. Every stored write gets a
 * server revision, and clients pull everything after the (revision, key)
 * cursor they last saw.
 */

export interface SyncRecord {
  key: string;
  updatedAt: number;
  /** Preserve model fields verbatim, including deletedAt and trashRootId on folders and notes. */
  data: Record<string, unknown>;
  unlockBase?: string;
}

export interface StoredRecord extends SyncRecord {
  rev: number;
  staged?: { attempt: string; record: SyncRecord };
  committedRotation?: string;
}

export interface IndexEntry {
  key: string;
  rev: number;
  stagedAttempt?: string;
  lockRevision?: string;
}

/** What the sync rules need from storage. */
export interface RecordStore {
  prepareWrite?(): Promise<void>;
  /** Returns the first of `count` revisions, at least `from` and above every one given before. */
  reserveRevisions?(from: number, count: number): Promise<number>;
  verifyRead?(): Promise<void>;
  scrubLegacyPage?(cursor: string): Promise<{ rewritten: number; removedStages: number; cursor: string | null }>;
  get(key: string): Promise<StoredRecord | null>;
  put(record: StoredRecord, existing: StoredRecord | null): Promise<void>;
  /** Publishes a fully validated legacy batch at one commit point. */
  putBatch(writes: Iterable<{ record: StoredRecord; existing: StoredRecord | null }>): Promise<void>;
  /** Every stored record's key and revision, without bodies. */
  index(): Promise<IndexEntry[]>;
}

export interface PushResponse {
  accepted: { key: string; updatedAt: number }[];
  newer: SyncRecord[];
  rejectedLocks?: string[];
  rejectedPlaintext?: string[];
}

export interface PullResponse {
  records: SyncRecord[];
  cursor: string;
  hasMore: boolean;
  protocolVersion: number;
  passwordCheck?: SyncRecord;
}

export const PASSWORD_CHECK_KEY = 'lock/password-check';
const UNVERIFIED_LEGACY = 'unverified-legacy';
const KEY_PATTERN = /^(note|folder)\/[A-Za-z0-9_-]{1,64}$/;
export const MAX_PUSH = 200;
export const PAGE_SIZE = 200;
export const PROTOCOL_VERSION = 4;
/** Revisions are milliseconds times this, plus the record's place in its push. */
const REV_SCALE = 1000;
/**
 * A reader can list the bucket while a push writes to it, and miss an earlier
 * write than the last one it saw. The first page of each sync re-reads this
 * window; applying a record twice is harmless because the newer updatedAt wins.
 */
export const CLOCK_SKEW_MS = 10_000;

export class BadRequest extends Error {}
export class WriteConflict extends Error {}
export class LegacyLockConflict extends Error {}

export class RotationConflict extends Error {
  constructor() {
    super('The locked notes changed during password rotation. Your changes are still on this device.');
  }
}

export function parsePush(body: unknown): SyncRecord[] {
  if (!isObject(body) || !Array.isArray(body.records)) {
    throw new BadRequest('Expected {"records": [...]}');
  }
  if (body.records.length > MAX_PUSH) {
    throw new BadRequest(`Push at most ${MAX_PUSH} records at a time`);
  }
  return body.records.map(parseRecord);
}

/** Limit outstanding R2 calls and settle them before the writer queue can advance. */
async function mapConcurrent<T, R>(
  items: readonly T[],
  action: (item: T) => Promise<R>,
): Promise<R[]> {
  const concurrency = 6;
  const results: R[] = [];
  for (let start = 0; start < items.length; start += concurrency) {
    const group = items.slice(start, start + concurrency);
    for (const result of await Promise.allSettled(group.map(action))) {
      if (result.status === 'rejected') throw result.reason;
      results.push(result.value);
    }
  }
  return results;
}

export async function push(
  store: RecordStore,
  records: SyncRecord[],
  now: () => number,
  { legacy = false } = {},
): Promise<PushResponse> {
  const accepted: PushResponse['accepted'] = [];
  const newer: SyncRecord[] = [];
  const rejectedLocks: string[] = [];
  const rejectedPlaintext: string[] = [];
  const clock = now() * REV_SCALE;
  const base = await store.reserveRevisions?.(clock, records.length) ?? clock;
  // These records cannot change the check or depend on another write in this push.
  const canPrefetch = !legacy && records.length > 1 &&
    records.every(({ key, data, unlockBase }) =>
      key !== PASSWORD_CHECK_KEY && data.lock == null && data.purged !== true && unlockBase == null) &&
    new Set(records.map(({ key }) => key)).size === records.length;
  const readGroupSize = 24;
  let prefetched = new Map<string, StoredRecord | null>();
  // Validate legacy batches before performing any writes. The v1 client
  // cannot acknowledge part of a batch when it receives a lock conflict.
  const writes = new Map<string, { record: StoredRecord; existing: StoredRecord | null }>();
  const get = async (key: string) =>
    writes.get(key)?.record ?? (prefetched.has(key) ? prefetched.get(key) ?? null : await store.get(key));
  const put = async (record: StoredRecord, existing: StoredRecord | null) => {
    // Keep v2 writes ordered so a pull cannot advance past an in-flight write.
    if (!legacy) return store.put(record, existing);
    const prior = writes.get(record.key);
    writes.set(record.key, { record, existing: prior ? prior.existing : existing });
  };
  let checkRaw = await get(PASSWORD_CHECK_KEY);
  let check = visibleRecord(checkRaw, null);
  // An older client cannot bind an envelope to the check it used. If this
  // request tried to replace the check, reject its unbound notes too.
  let rejectedLegacyCheck = false;
  const ordered = [
    ...records.filter((record) => record.key === PASSWORD_CHECK_KEY),
    ...records.filter((record) => record.key !== PASSWORD_CHECK_KEY),
  ];
  for (const [index, submitted] of ordered.entries()) {
    if (canPrefetch && index % readGroupSize === 0) {
      const group = ordered.slice(index, index + readGroupSize);
      prefetched = new Map(await mapConcurrent(group, async ({ key }) =>
        [key, await store.get(key)] as const));
    }
    const isCheck = submitted.key === PASSWORD_CHECK_KEY;
    const raw = isCheck ? checkRaw : await get(submitted.key);
    const existing = visibleRecord(raw, check);
    const priorLock = existing?.data.lock;
    const purging = submitted.data.purged === true && submitted.key.startsWith('note/');
    if (existing && isObject(priorLock) && (purging || !isObject(submitted.data.lock)) &&
        (submitted.unlockBase == null || submitted.unlockBase !== priorLock.mac ||
          existing.updatedAt > submitted.updatedAt)) {
      rejectedPlaintext.push(submitted.key);
      newer.push(publicRecord(existing));
      continue;
    }
    const record = isCheck ? submitted : purging ? scrubTombstone(submitted) :
      bindLock(submitted, existing, check, rejectedLegacyCheck);
    if (record && check && !('previousRevision' in check.data) &&
        isObject(record.data.lock) && record.data.lock.passwordRevision === passwordSalt(check)) {
      const versioned = { ...check, data: { ...check.data, previousRevision: null } };
      await put(versioned, checkRaw);
      checkRaw = check = versioned;
    }
    if (!record || (isCheck && check && passwordSalt(submitted) !== passwordSalt(check))) {
      if (isCheck && !('previousRevision' in submitted.data)) rejectedLegacyCheck = true;
      rejectedLocks.push(submitted.key);
      if (existing) newer.push(publicRecord(existing));
      continue;
    }
    if (isCheck && existing && passwordSalt(record) === passwordSalt(existing)) {
      accepted.push({ key: record.key, updatedAt: record.updatedAt });
      continue;
    }
    if (existing?.updatedAt === record.updatedAt &&
        JSON.stringify(existing.data) === JSON.stringify(publicRecord(record).data)) {
      if (isCommitted(raw?.staged?.attempt, check)) {
        await put({ ...publicRecord(existing), rev: existing.rev }, raw);
      }
      accepted.push({ key: record.key, updatedAt: record.updatedAt });
      continue;
    }
    if (existing && existing.updatedAt > record.updatedAt) {
      if (isObject(record.data.lock) && 'passwordRevision' in record.data.lock &&
          (!isObject(existing.data.lock) ||
            existing.data.lock.passwordRevision !== record.data.lock.passwordRevision)) {
        rejectedLocks.push(record.key);
      }
      newer.push(publicRecord(existing));
      continue;
    }
    const rev = Math.max(base + index, (existing?.rev ?? 0) + 1);
    const stored = { ...publicRecord(existing?.updatedAt === record.updatedAt ? later(record) : record), rev };
    await put(stored, raw);
    if (isCheck) checkRaw = check = stored;
    accepted.push({ key: record.key, updatedAt: record.updatedAt });
  }
  if (legacy && (rejectedLocks.length || rejectedPlaintext.length)) {
    throw new LegacyLockConflict('Update Raynotes to sync these Note Lock changes.');
  }
  if (legacy && writes.size) await store.putBatch(writes.values());
  return {
    accepted, newer,
    ...(rejectedLocks.length ? { rejectedLocks } : {}),
    ...(rejectedPlaintext.length ? { rejectedPlaintext } : {}),
  };
}

/** Devices ignore a version they already have, so different content needs a later one. */
function later(record: SyncRecord): SyncRecord {
  const updatedAt = record.updatedAt + 1;
  return { ...record, updatedAt, data: { ...record.data, updatedAt } };
}

export function acceptPasswordCheck(next: SyncRecord, current: SyncRecord): boolean {
  if (passwordSalt(next) === passwordSalt(current)) return true;
  const history = previousRevisions(next);
  return next.updatedAt > current.updatedAt &&
    next.data.previousRevision === passwordSalt(current) &&
    [passwordSalt(current), ...previousRevisions(current)].every((revision) => history.includes(revision));
}

export function previousRevisions(check: SyncRecord): string[] {
  return (check.data.previousRevisions as string[] | undefined) ?? [];
}

function scrubTombstone(record: SyncRecord): SyncRecord {
  const { id, folderId, createdAt, updatedAt, editedAt, deletedAt } = record.data;
  return {
    ...record,
    data: {
      id, folderId, createdAt, updatedAt, editedAt, deletedAt, purged: true,
      document: {}, title: '', preview: '', plainText: '', tags: [],
    },
  };
}

function bindLock(
  record: SyncRecord,
  existing: SyncRecord | null,
  check: SyncRecord | null,
  rejectedLegacyCheck: boolean,
): SyncRecord | null {
  if (!record.key.startsWith('note/') || !isObject(record.data.lock)) return record;
  const lock = record.data.lock;
  const previous = existing?.data.lock;
  const priorLock = isObject(previous) ? previous : null;
  const revision = check ? passwordSalt(check) : null;
  const supplied = lock.passwordRevision;
  const existingRevision = priorLock?.passwordRevision;
  const sameKey = priorLock?.salt === lock.salt;
  const mayQuarantine = !priorLock ||
    (sameKey && (existingRevision == null || existingRevision === UNVERIFIED_LEGACY));
  if (supplied === UNVERIFIED_LEGACY) {
    if (!mayQuarantine) return null;
  } else if (typeof supplied === 'string') {
    if (supplied !== revision) {
      // Metadata changes may keep an older envelope. Content changes must re-seal.
      if (!check || !previousRevisions(check).includes(supplied) ||
          !priorLock || existingRevision !== supplied ||
          !['v', 'kdf', 'iterations', 'salt', 'nonce', 'data', 'mac'].every(
            (field) => priorLock[field] === lock[field],
          )) return null;
    }
  } else if (rejectedLegacyCheck || (check && 'previousRevision' in check.data)) {
    const usesCurrentKey = priorLock && sameKey && existingRevision === revision;
    if (!usesCurrentKey && !mayQuarantine) return null;
    // Existing salts identify keys; new legacy keys need password verification on recovery.
    record = {
      ...record,
      data: {
        ...record.data,
        lock: { ...lock, passwordRevision: usesCurrentKey ? revision : UNVERIFIED_LEGACY },
      },
    };
  }
  if (lock.rotationBase != null && priorLock &&
      priorLock.salt !== lock.salt && priorLock.mac !== lock.rotationBase) {
    return null;
  }
  return record;
}

function scrubLocked(record: SyncRecord): SyncRecord {
  const title = typeof record.data.title === 'string' ? record.data.title : '';
  return {
    ...record,
    data: {
      ...record.data,
      document: { document: {
        type: 'page',
        children: [{
          type: 'heading',
          data: { level: 1, delta: title ? [{ insert: title }] : [] },
        }],
      } },
      preview: '',
      plainText: title,
      tags: [],
    },
  };
}

export async function pull(
  store: RecordStore,
  since: string,
  rewind: boolean,
  includePasswordCheck = false,
): Promise<PullResponse> {
  const check = visibleRecord(await store.get(PASSWORD_CHECK_KEY), null);
  const start = startPosition(parseCursor(since), rewind);
  const due = (await store.index())
    .map((entry) => ({
      ...entry,
      rev: isCommitted(entry.stagedAttempt, check) ? check.rev : entry.rev,
    }))
    .filter((e) => e.rev > 0 && e.key !== PASSWORD_CHECK_KEY && compare(e, start) > 0)
    .sort(compare);
  const page = due.slice(0, PAGE_SIZE);
  const records = (await mapConcurrent(page, async ({ key }) =>
    visibleRecord(await store.get(key), check)))
    .filter((record) => record !== null)
    .map(publicRecord);
  const last = page.at(-1);
  // The check is read on the first page, including by clients whose cursor
  // already passed the revision at which the check was first written.
  if (visibleRecord(await store.get(PASSWORD_CHECK_KEY), null)?.rev !== check?.rev) {
    throw new WriteConflict();
  }
  await store.verifyRead?.();
  return {
    protocolVersion: PROTOCOL_VERSION,
    ...(includePasswordCheck && check ? { passwordCheck: publicRecord(check) } : {}),
    records,
    cursor: last ? formatCursor(laterOf(last, parseCursor(since))) : since,
    hasMore: due.length > page.length,
  };
}

export function parseCursor(value: string): IndexEntry {
  const bar = value.indexOf('|');
  const rev = Number(bar < 0 ? value : value.slice(0, bar));
  return {
    rev: Number.isSafeInteger(rev) && rev > 0 ? rev : 0,
    key: bar < 0 ? '' : value.slice(bar + 1),
  };
}

export function formatCursor({ rev, key }: IndexEntry): string {
  return `${rev}|${key}`;
}

function startPosition(cursor: IndexEntry, rewind: boolean): IndexEntry {
  if (!rewind) return cursor;
  return { rev: Math.max(0, cursor.rev - CLOCK_SKEW_MS * REV_SCALE), key: '' };
}

function compare(a: IndexEntry, b: IndexEntry): number {
  return a.rev - b.rev || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0);
}

function laterOf(a: IndexEntry, b: IndexEntry): IndexEntry {
  return compare(a, b) >= 0 ? a : b;
}

function parseRecord(value: unknown): SyncRecord {
  if (
    !isObject(value) ||
    typeof value.key !== 'string' ||
    (value.key !== PASSWORD_CHECK_KEY && !KEY_PATTERN.test(value.key)) ||
    typeof value.updatedAt !== 'number' ||
    !Number.isSafeInteger(value.updatedAt) ||
    !isObject(value.data)
  ) {
    throw new BadRequest('Each record needs key, updatedAt and data');
  }
  if (value.key === PASSWORD_CHECK_KEY) {
    const check = value.data.check;
    const parent = value.data.previousRevision;
    const history = value.data.previousRevisions;
    if (history !== undefined &&
        (!Array.isArray(history) || !history.every((revision) => typeof revision === 'string'))) {
      throw new BadRequest('Expected previous Note Lock revisions');
    }
    if (parent != null && typeof parent !== 'string') {
      throw new BadRequest('Expected a Note Lock password revision');
    }
    if (!isEnvelope(check)) {
      throw new BadRequest('Expected a Note Lock password check');
    }
  }
  if (value.unlockBase !== undefined && typeof value.unlockBase !== 'string') {
    throw new BadRequest('Expected the lock being removed');
  }
  return {
    key: value.key, updatedAt: value.updatedAt, data: value.data,
    ...(typeof value.unlockBase === 'string' ? { unlockBase: value.unlockBase } : {}),
  };
}

export function passwordSalt(record: SyncRecord): string {
  return (record.data.check as { salt: string }).salt;
}

export function publicRecord({ key, updatedAt, data }: SyncRecord): SyncRecord {
  const record = { key, updatedAt, data };
  if (!key.startsWith('note/')) return record;
  if (data.purged === true) return scrubTombstone(record);
  return isObject(data.lock) ? scrubLocked(record) : record;
}

export function isCommitted(
  attempt: string | undefined,
  check: StoredRecord | null,
): check is StoredRecord {
  return attempt !== undefined && check?.committedRotation === attempt;
}

export function visibleRecord(
  record: StoredRecord | null,
  check: StoredRecord | null,
): StoredRecord | null {
  if (record?.staged && isCommitted(record.staged.attempt, check)) {
    return { ...record.staged.record, rev: check.rev };
  }
  return record && record.rev > 0 ? record : null;
}

export function isEnvelope(value: unknown): value is Record<string, unknown> {
  return isObject(value) && value.v === 1 && value.kdf === 'pbkdf2-sha256' &&
    typeof value.iterations === 'number' && Number.isSafeInteger(value.iterations) &&
    value.iterations > 0 &&
    ['salt', 'nonce', 'data', 'mac'].every((key) => typeof value[key] === 'string');
}

export function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
