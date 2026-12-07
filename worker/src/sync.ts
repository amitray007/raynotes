/**
 * Sync rules, independent of storage so they can be tested without R2.
 *
 * Each record is stored once under its sync key. The newer
 * client `updatedAt` wins. Every stored write gets a server revision, and
 * clients pull everything after the (revision, key) cursor they last saw.
 */

export interface SyncRecord {
  key: string;
  updatedAt: number;
  /** Preserve model fields verbatim, including deletedAt and trashRootId on folders and notes. */
  data: Record<string, unknown>;
}

export interface StoredRecord extends SyncRecord {
  rev: number;
}

export interface IndexEntry {
  key: string;
  rev: number;
}

/** What the sync rules need from storage. */
export interface RecordStore {
  get(key: string): Promise<StoredRecord | null>;
  put(record: StoredRecord): Promise<void>;
  /** Every stored record's key and revision, without bodies. */
  index(): Promise<IndexEntry[]>;
}

export interface PushResponse {
  accepted: { key: string; updatedAt: number }[];
  newer: SyncRecord[];
}

export interface PullResponse {
  records: SyncRecord[];
  cursor: string;
  hasMore: boolean;
  passwordCheck?: SyncRecord;
}

const PASSWORD_CHECK_KEY = 'lock/password-check';
const KEY_PATTERN = /^(note|folder)\/[A-Za-z0-9_-]{1,64}$/;
export const MAX_PUSH = 200;
export const PAGE_SIZE = 200;
/** Revisions are milliseconds times this, plus the record's place in its push. */
const REV_SCALE = 1000;
/**
 * Revisions come from the Worker clock, and two isolates can disagree slightly.
 * The first page of each sync re-reads this window; applying a record twice is
 * harmless because the newer updatedAt wins.
 */
export const CLOCK_SKEW_MS = 10_000;

export class BadRequest extends Error {}

export function parsePush(body: unknown): SyncRecord[] {
  if (!isObject(body) || !Array.isArray(body.records)) {
    throw new BadRequest('Expected {"records": [...]}');
  }
  if (body.records.length > MAX_PUSH) {
    throw new BadRequest(`Push at most ${MAX_PUSH} records at a time`);
  }
  return body.records.map(parseRecord);
}

export async function push(
  store: RecordStore,
  records: SyncRecord[],
  now: () => number,
): Promise<PushResponse> {
  const accepted: PushResponse['accepted'] = [];
  const newer: SyncRecord[] = [];
  const base = now() * REV_SCALE;
  for (const [index, record] of records.entries()) {
    const existing = await store.get(record.key);
    if (existing && (
      existing.updatedAt > record.updatedAt ||
      (record.key === PASSWORD_CHECK_KEY && existing.updatedAt === record.updatedAt &&
        passwordSalt(existing) > passwordSalt(record))
    )) {
      newer.push(publicRecord(existing));
      continue;
    }
    const rev = Math.max(base + index, (existing?.rev ?? 0) + 1);
    await store.put({ ...record, rev });
    accepted.push({ key: record.key, updatedAt: record.updatedAt });
  }
  return { accepted, newer };
}

export async function pull(
  store: RecordStore,
  since: string,
  rewind: boolean,
  includePasswordCheck = false,
): Promise<PullResponse> {
  const start = startPosition(parseCursor(since), rewind);
  const due = (await store.index())
    .filter((e) => e.key !== PASSWORD_CHECK_KEY && compare(e, start) > 0)
    .sort(compare);
  const page = due.slice(0, PAGE_SIZE);
  const records: SyncRecord[] = [];
  for (const entry of page) {
    const stored = await store.get(entry.key);
    if (stored) records.push(publicRecord(stored));
  }
  const last = page.at(-1);
  // The check is read on the first page, including by clients whose cursor
  // already passed the revision at which the check was first written.
  const passwordCheck = includePasswordCheck ? await store.get(PASSWORD_CHECK_KEY) : null;
  return {
    ...(passwordCheck ? { passwordCheck: publicRecord(passwordCheck) } : {}),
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
    if (!isObject(check) || check.v !== 1 || check.kdf !== 'pbkdf2-sha256' ||
        typeof check.iterations !== 'number' || !Number.isSafeInteger(check.iterations) ||
        check.iterations < 1 ||
        !['salt', 'nonce', 'data', 'mac'].every((key) => typeof check[key] === 'string')) {
      throw new BadRequest('Expected a Note Lock password check');
    }
  }
  return { key: value.key, updatedAt: value.updatedAt, data: value.data };
}

function passwordSalt(record: SyncRecord): string {
  return (record.data.check as { salt: string }).salt;
}

function publicRecord({ key, updatedAt, data }: StoredRecord): SyncRecord {
  return { key, updatedAt, data };
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}
