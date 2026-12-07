import type { IndexEntry, RecordStore, StoredRecord } from './sync';

const PREFIX = 'records/';

/** Stores each record as one R2 object; the revision rides in custom metadata. */
export class R2RecordStore implements RecordStore {
  constructor(private readonly bucket: R2Bucket) {}

  async get(key: string): Promise<StoredRecord | null> {
    const object = await this.bucket.get(PREFIX + key);
    return object ? ((await object.json()) as StoredRecord) : null;
  }

  async put(record: StoredRecord): Promise<void> {
    await this.bucket.put(PREFIX + record.key, JSON.stringify(record), {
      httpMetadata: { contentType: 'application/json' },
      customMetadata: { rev: String(record.rev) },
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
        });
      }
      cursor = page.truncated ? page.cursor : undefined;
    } while (cursor);
    return entries;
  }
}
