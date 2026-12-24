import { BadRequest, isObject, publicRecord, WriteConflict, type IndexEntry, type RecordStore, type StoredRecord, type SyncRecord } from './sync';

const PREFIX = 'records/';
const IN_FLIGHT = 'inFlightR2Write';
const LAST_REVISION = 'lastRevision';
const BATCH_PREFIX = 'legacy-push/';
const BATCH_MARKER = BATCH_PREFIX + 'marker';
const SCRUB_PAGE_SIZE = 16;
const NONCE_BYTES = 12;
const utf8 = new TextEncoder();
const batchRow = (attempt: string, key: string) => `legacy-push/${attempt}/${key}`;

interface BatchMarker {
  attempt: string;
  entries: IndexEntry[];
  committed: boolean;
  sealKey?: string;
}

/** Stores each record as one R2 object; the revision rides in custom metadata. */
export class R2RecordStore implements RecordStore {
  private readonly etags = new WeakMap<StoredRecord, string>();
  private batch?: Promise<{ marker: BatchMarker; etag: string } | null>;

  constructor(
    private readonly bucket: R2Bucket,
    private readonly writer?: DurableObjectStorage,
  ) {}

  async get(key: string): Promise<StoredRecord | null> {
    const { marker } = await (this.batch ??= this.readBatch()) ?? {};
    if (marker?.committed && marker.entries.some((entry) => entry.key === key)) {
      // If a writer already removed the stage, the canonical object has
      // the committed record or a later update.
      const staged = await this.readStage(marker, key);
      if (staged) return staged;
    }
    const { record } = await this.scrubCanonical(PREFIX + key);
    return record;
  }

  async verifyRead(): Promise<void> {
    const start = await this.batch;
    const end = await this.readBatch();
    // A reader whose index overlapped the commit or cleanup must retry.
    if (start?.etag !== end?.etag) throw new WriteConflict();
  }

  private async readRecord(path: string): Promise<StoredRecord | null> {
    const object = await this.bucket.get(path);
    if (!object) return null;
    const { writeId: _, ...record } = await object.json<StoredRecord & { writeId?: string }>();
    this.etags.set(record, object.httpEtag);
    return record;
  }

  private async scrubCanonical(path: string) {
    const current = await this.readRecord(path);
    if (!current) return { record: null, rewritten: false };
    const record = scrubStoredRecord(current);
    if (record === current) return { record, rewritten: false };
    // Readers can race a writer. Keep the logical revision and require the observed ETag.
    const written = await this.write(record, this.etag(current));
    if (!written) throw new WriteConflict();
    this.etags.set(record, written.httpEtag);
    return { record, rewritten: true };
  }

  async scrubLegacyPage(cursor: string) {
    if (cursor === 'stages') {
      // prepareWrite already finalized or abandoned the tracked batch.
      const page = await this.bucket.list({ prefix: BATCH_PREFIX, limit: SCRUB_PAGE_SIZE });
      const orphanKeys = page.objects.map(({ key }) => key).filter((key) => key !== BATCH_MARKER);
      if (orphanKeys.length) await this.bucket.delete(orphanKeys);
      return { rewritten: 0, removedStages: orphanKeys.length, cursor: page.truncated ? 'stages' : null };
    }
    if (cursor && !cursor.startsWith('records:')) throw new BadRequest('Invalid scrub cursor');
    const page = await this.bucket.list({
      prefix: PREFIX + 'note/',
      cursor: cursor.slice('records:'.length) || undefined,
      limit: SCRUB_PAGE_SIZE,
    });
    let rewritten = 0;
    for (const { key } of page.objects) {
      if ((await this.scrubCanonical(key)).rewritten) rewritten++;
    }
    return { rewritten, removedStages: 0, cursor: page.truncated ? `records:${page.cursor}` : 'stages' };
  }

  private async readStage(marker: BatchMarker, key: string): Promise<StoredRecord | null> {
    const path = batchRow(marker.attempt, key);
    if (!marker.sealKey) {
      const legacy = await this.readRecord(path);
      return legacy && scrubStoredRecord(legacy);
    }
    const object = await this.bucket.get(path);
    if (!object) return null;
    const sealed = new Uint8Array(await object.arrayBuffer());
    const sealKey = await crypto.subtle.importKey(
      'raw', Uint8Array.from(atob(marker.sealKey), (byte) => byte.charCodeAt(0)),
      'AES-GCM', false, ['decrypt'],
    );
    const clear = await crypto.subtle.decrypt(
      stageCipher(path, sealed.subarray(0, NONCE_BYTES)), sealKey, sealed.subarray(NONCE_BYTES),
    );
    return JSON.parse(new TextDecoder().decode(clear)) as StoredRecord;
  }

  private async readBatch(): Promise<{ marker: BatchMarker; etag: string } | null> {
    const object = await this.bucket.get(BATCH_MARKER);
    if (!object) return null;
    return { marker: await object.json<BatchMarker>(), etag: object.httpEtag };
  }

  async prepareWrite(): Promise<void> {
    const pending = await this.writer?.get<{ key: string; etag: string | null }>(IN_FLIGHT);
    if (pending) {
      if (pending.key === BATCH_MARKER) {
        const current = await this.readBatch();
        if ((current?.etag ?? null) === pending.etag) {
          await this.writeBatchMarker(current?.marker ?? emptyBatch(), pending.etag);
        }
      } else {
        const current = await this.readRecord(PREFIX + pending.key);
        const etag = this.etag(current);
        if (etag === pending.etag) {
          // A reset writer may still have a dispatched R2 put. Change the ETag
          // it used before the next request validates or writes anything.
          const unchanged = current ?? { key: pending.key, updatedAt: 0, rev: 0, data: {} };
          await this.write(unchanged, etag);
        }
      }
      await this.writer?.delete(IN_FLIGHT);
    }
    const batch = await this.readBatch();
    if (batch?.marker.entries.length) await this.finishBatch(batch.marker, batch.etag);
    this.batch = Promise.resolve(null);
  }

  async reserveRevisions(from: number, count: number): Promise<number> {
    if (!this.writer) return from;
    const last = await this.writer.get<number>(LAST_REVISION) ??
      (await this.index()).reduce((highest, { rev }) => Math.max(highest, rev), 0);
    const first = Math.max(from, last + 1);
    await this.writer.put(LAST_REVISION, first + count - 1);
    return first;
  }

  async putBatch(writes: Iterable<{ record: StoredRecord; existing: StoredRecord | null }>): Promise<void> {
    const rows = [...writes];
    if (rows.length === 1) {
      const { record, existing } = rows[0]!;
      return this.put(record, existing);
    }
    const marker: BatchMarker = {
      attempt: crypto.randomUUID(),
      entries: rows.map(({ record }) => entryFor(record)),
      committed: false,
    };
    // A preparing marker lists the stage objects for cleanup after an interruption.
    const preparing = await this.saveBatchMarker(marker, (await this.readBatch())?.etag ?? null);
    const keyBytes = crypto.getRandomValues(new Uint8Array(32));
    const sealKey = await crypto.subtle.importKey('raw', keyBytes, 'AES-GCM', false, ['encrypt']);
    for (const { record } of rows) {
      const path = batchRow(marker.attempt, record.key);
      const nonce = crypto.getRandomValues(new Uint8Array(NONCE_BYTES));
      const clear = utf8.encode(JSON.stringify(scrubStoredRecord(record)));
      const ciphertext = await crypto.subtle.encrypt(stageCipher(path, nonce), sealKey, clear);
      const sealed = new Uint8Array(NONCE_BYTES + ciphertext.byteLength);
      sealed.set(nonce);
      sealed.set(new Uint8Array(ciphertext), NONCE_BYTES);
      await this.bucket.put(path, sealed);
    }
    // A late stage PUT stays sealed. Only the conditional commit publishes the key.
    const committed = { ...marker, committed: true, sealKey: btoa(String.fromCharCode(...keyBytes)) };
    const etag = await this.saveBatchMarker(committed, preparing);
    this.batch = Promise.resolve({ marker: committed, etag });
  }

  private async finishBatch(marker: BatchMarker, etag: string): Promise<void> {
    if (marker.committed) {
      for (const { key } of marker.entries) {
        const staged = await this.readStage(marker, key);
        if (!staged) throw new WriteConflict();
        const current = await this.readRecord(PREFIX + key);
        if (JSON.stringify(current) !== JSON.stringify(staged)) {
          await this.put(staged, current);
        }
      }
      const { sealKey: _, ...preparing } = marker;
      etag = await this.saveBatchMarker({ ...preparing, committed: false }, etag);
    }
    await this.bucket.delete(marker.entries.map(({ key }) => batchRow(marker.attempt, key)));
    await this.saveBatchMarker(emptyBatch(), etag);
  }

  private async saveBatchMarker(marker: BatchMarker, etag: string | null): Promise<string> {
    await this.writer?.put(IN_FLIGHT, { key: BATCH_MARKER, etag });
    const written = await this.writeBatchMarker(marker, etag);
    await this.writer?.delete(IN_FLIGHT);
    if (!written) throw new WriteConflict();
    return written.httpEtag;
  }

  private writeBatchMarker(marker: BatchMarker, etag: string | null): Promise<R2Object | null> {
    return this.bucket.put(BATCH_MARKER, JSON.stringify({ ...marker, writeId: crypto.randomUUID() }), {
      onlyIf: condition(etag),
    });
  }

  async put(record: StoredRecord, existing: StoredRecord | null): Promise<void> {
    const etag = this.etag(existing);
    await this.writer?.put(IN_FLIGHT, { key: record.key, etag });
    const written = await this.write(record, etag);
    await this.writer?.delete(IN_FLIGHT);
    if (!written) throw new WriteConflict();
    this.etags.set(record, written.httpEtag);
  }

  private etag(record: StoredRecord | null): string | null {
    return record ? this.etags.get(record)! : null;
  }

  private write(record: StoredRecord, etag: string | null): Promise<R2Object | null> {
    record = scrubStoredRecord(record);
    const { lockRevision, stagedAttempt } = entryFor(record);
    return this.bucket.put(PREFIX + record.key, JSON.stringify({
      ...record,
      // Identical payloads must also invalidate an earlier conditional write.
      writeId: crypto.randomUUID(),
    }), {
      onlyIf: condition(etag),
      httpMetadata: { contentType: 'application/json' },
      customMetadata: {
        rev: String(record.rev),
        lockRevision,
        ...(stagedAttempt ? { stagedAttempt } : {}),
      },
    });
  }

  async index(): Promise<IndexEntry[]> {
    const { marker } = await (this.batch ??= this.readBatch()) ?? {};
    const entries = new Map<string, IndexEntry>();
    let cursor: string | undefined;
    do {
      const page = await this.bucket.list({ prefix: PREFIX, cursor, include: ['customMetadata'] });
      for (const object of page.objects) {
        const key = object.key.slice(PREFIX.length);
        entries.set(key, {
          key,
          rev: Number(object.customMetadata?.rev ?? 0),
          lockRevision: object.customMetadata?.lockRevision,
          stagedAttempt: object.customMetadata?.stagedAttempt,
        });
      }
      cursor = page.truncated ? page.cursor : undefined;
    } while (cursor);
    if (marker?.committed) {
      for (const entry of marker.entries) entries.set(entry.key, entry);
    }
    return [...entries.values()];
  }
}

function stageCipher(path: string, iv: Uint8Array) {
  return { name: 'AES-GCM', iv, additionalData: utf8.encode(path) };
}

function scrubStoredRecord(record: StoredRecord): StoredRecord {
  const data = scrubData(record);
  const staged = record.staged;
  const stagedData = staged && scrubData(staged.record);
  if (data === record.data && stagedData === staged?.record.data) return record;
  return {
    ...record,
    data,
    ...(staged && stagedData ? { staged: { ...staged, record: { ...staged.record, data: stagedData } } } : {}),
  };
}

function scrubData(record: SyncRecord) {
  if (!record.key.startsWith('note/') ||
      (!isObject(record.data.lock) && record.data.purged !== true)) return record.data;
  const clean = publicRecord(record).data;
  if (record.data.purged === true) {
    // The persisted JSON omits optional tombstone fields that were absent on input.
    return JSON.stringify(clean) === JSON.stringify(record.data) ? record.data : clean;
  }
  const keys = Object.keys(clean);
  const unchanged = keys.length === Object.keys(record.data).length && keys.every((key) =>
    Object.hasOwn(record.data, key) && (clean[key] === record.data[key] ||
      ((key === 'document' || key === 'tags') &&
        JSON.stringify(clean[key]) === JSON.stringify(record.data[key]))),
  );
  return unchanged ? record.data : clean;
}

function emptyBatch(): BatchMarker {
  return { attempt: '', entries: [], committed: false };
}

function entryFor({ key, rev, data, staged }: StoredRecord) {
  return {
    key,
    rev,
    lockRevision: isObject(data.lock) ? String(data.lock.passwordRevision ?? '') : '-',
    stagedAttempt: staged?.attempt,
  };
}

function condition(etag: string | null): Headers {
  return new Headers(etag ? { 'if-match': etag } : { 'if-none-match': '*' });
}
