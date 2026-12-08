import { isObject, WriteConflict, type IndexEntry, type RecordStore, type StoredRecord } from './sync';

const PREFIX = 'records/';
const IN_FLIGHT = 'inFlightR2Write';
const BATCH_MARKER = 'legacy-push/marker';
const batchRow = (attempt: string, key: string) => `legacy-push/${attempt}/${key}`;

interface BatchMarker {
  attempt: string;
  entries: IndexEntry[];
  committed: boolean;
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
      const staged = await this.readRecord(batchRow(marker.attempt, key));
      if (staged) return staged;
    }
    return this.readRecord(PREFIX + key);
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
    for (const { record } of rows) {
      await this.bucket.put(batchRow(marker.attempt, record.key), JSON.stringify(record));
    }
    // One conditional R2 PUT publishes every prepared record to readers.
    const committed = { ...marker, committed: true };
    const etag = await this.saveBatchMarker(committed, preparing);
    this.batch = Promise.resolve({ marker: committed, etag });
  }

  private async finishBatch(marker: BatchMarker, etag: string): Promise<void> {
    if (marker.committed) {
      for (const { key } of marker.entries) {
        const staged = await this.readRecord(batchRow(marker.attempt, key));
        if (!staged) throw new WriteConflict();
        const current = await this.readRecord(PREFIX + key);
        if (JSON.stringify(current) !== JSON.stringify(staged)) {
          await this.put(staged, current);
        }
      }
      etag = await this.saveBatchMarker({ ...marker, committed: false }, etag);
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
