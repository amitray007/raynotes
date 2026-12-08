import { isObject, WriteConflict, type IndexEntry, type RecordStore, type StoredRecord } from './sync';

const PREFIX = 'records/';
const IN_FLIGHT = 'inFlightR2Write';

/** Stores each record as one R2 object; the revision rides in custom metadata. */
export class R2RecordStore implements RecordStore {
  private readonly etags = new WeakMap<StoredRecord, string>();

  constructor(
    private readonly bucket: R2Bucket,
    private readonly writer?: DurableObjectStorage,
  ) {}

  async get(key: string): Promise<StoredRecord | null> {
    const object = await this.bucket.get(PREFIX + key);
    if (!object) return null;
    const record = await object.json<StoredRecord>();
    this.etags.set(record, object.httpEtag);
    return record;
  }

  async prepareWrite(): Promise<void> {
    const pending = await this.writer?.get<{ key: string; etag: string | null }>(IN_FLIGHT);
    if (!pending) return;
    const current = await this.get(pending.key);
    const etag = this.etag(current);
    if (etag === pending.etag) {
      // A reset writer may still have a dispatched R2 put. Change the ETag it
      // used before the new writer validates a rotation or writes any notes.
      const unchanged = current ?? { key: pending.key, updatedAt: 0, rev: 0, data: {} };
      await this.write(unchanged, etag);
    }
    await this.writer?.delete(IN_FLIGHT);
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
    const headers = new Headers();
    if (etag) headers.set('if-match', etag);
    else headers.set('if-none-match', '*');
    const lock = record.data.lock;
    const lockRevision = isObject(lock) ? String(lock.passwordRevision ?? '') : '-';
    return this.bucket.put(PREFIX + record.key, JSON.stringify({
      ...record,
      // Identical payloads must also invalidate an earlier conditional write.
      writeId: crypto.randomUUID(),
    }), {
      onlyIf: headers,
      httpMetadata: { contentType: 'application/json' },
      customMetadata: {
        rev: String(record.rev),
        lockRevision,
        ...(record.staged ? { stagedAttempt: record.staged.attempt } : {}),
      },
    });
  }

  async index(): Promise<IndexEntry[]> {
    const entries: IndexEntry[] = [];
    let cursor: string | undefined;
    do {
      const page = await this.bucket.list({ prefix: PREFIX, cursor, include: ['customMetadata'] });
      for (const object of page.objects) {
        entries.push({
          key: object.key.slice(PREFIX.length),
          rev: Number(object.customMetadata?.rev ?? 0),
          lockRevision: object.customMetadata?.lockRevision,
          stagedAttempt: object.customMetadata?.stagedAttempt,
        });
      }
      cursor = page.truncated ? page.cursor : undefined;
    } while (cursor);
    return entries;
  }
}
