import { WriteConflict, type IndexEntry, type RecordStore, type StoredRecord } from './sync';

const PREFIX = 'records/';

/** Stores each record as one R2 object; the revision rides in custom metadata. */
export class R2RecordStore implements RecordStore {
  private readonly etags = new WeakMap<StoredRecord, string>();

  constructor(private readonly bucket: R2Bucket) {}

  async get(key: string): Promise<StoredRecord | null> {
    const object = await this.bucket.get(PREFIX + key);
    if (!object) return null;
    const record = await object.json<StoredRecord>();
    this.etags.set(record, object.httpEtag);
    return record;
  }

  async put(record: StoredRecord, existing: StoredRecord | null): Promise<void> {
    const headers = new Headers();
    if (existing) headers.set('if-match', this.etags.get(existing)!);
    else headers.set('if-none-match', '*');
    // A timed-out writer may have already dispatched its put before the queue resets.
    const written = await this.bucket.put(PREFIX + record.key, JSON.stringify(record), {
      onlyIf: headers,
      httpMetadata: { contentType: 'application/json' },
      customMetadata: { rev: String(record.rev) },
    });
    if (!written) throw new WriteConflict();
    this.etags.set(record, written.httpEtag);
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
        });
      }
      cursor = page.truncated ? page.cursor : undefined;
    } while (cursor);
    return entries;
  }
}
