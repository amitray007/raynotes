/**
 * The parts of Cloudflare that the sync Worker runs on, small enough to stop at any call.
 * The Worker itself is the real `src/index.ts`. Only R2 and the Durable Object runtime are stand-ins.
 */
import worker, { SyncWrites, type Env } from '../../src/index';

export const TOKEN = 'simulated-token';

/** What happened to the R2 call that was running when the writer died. */
export type CrashMode = 'before' | 'after' | 'late';
export type CrashPlan = { at: number; mode: CrashMode };

type StoredObject = { bytes: Uint8Array; etag: string; customMetadata?: Record<string, string> };
type Gate = <T>(label: string, op: () => T | Promise<T>) => Promise<T>;

const openGate: Gate = async (_label, op) => op();
const utf8 = new TextDecoder();

/** One run of the Durable Object, from its first request until it is reset. */
class Life {
  dead = false;
  private reportDeath!: (error: Error) => void;
  private readonly died = new Promise<never>((_, reject) => {
    this.reportDeath = reject;
  });

  constructor() {
    this.died.catch(() => {});
  }

  end() {
    this.dead = true;
    this.reportDeath(new Error('The Durable Object was reset.'));
  }

  assertAlive() {
    if (this.dead) throw new Error('The Durable Object was reset.');
  }

  orDeath<T>(work: Promise<T>): Promise<T> {
    work.catch(() => {});
    return Promise.race([work, this.died]);
  }
}

export class SimCloudflare {
  readonly objects = new Map<string, StoredObject>();
  private readonly storage = new Map<string, unknown>();
  private readonly lateWrites: (() => void)[] = [];
  private writer?: { life: Life; object: SyncWrites };
  private crashPlan?: CrashPlan;
  private readonly env: Env;

  constructor(private readonly gate: Gate = openGate) {
    this.env = {
      NOTES: this.bucket(),
      SYNC_TOKEN: TOKEN,
      ALLOWED_ORIGINS: '*',
      SYNC_WRITES: {
        idFromName: (name: string) => name,
        get: () => ({ fetch: (request: Request) => this.write(request) }),
      } as unknown as DurableObjectNamespace,
    };
  }

  fetch(request: Request): Promise<Response> {
    return worker.fetch(request, this.env);
  }

  /** Reads R2 without passing the gate, for assertions. */
  directBucket(): R2Bucket {
    return this.bucket(undefined, openGate);
  }

  text(path: string): string | undefined {
    const object = this.objects.get(path);
    return object && utf8.decode(object.bytes);
  }

  crashOn(plan: CrashPlan) {
    this.crashPlan = { ...plan };
  }

  get crashArmed() {
    return this.crashPlan !== undefined;
  }

  resetWriter() {
    this.writer?.life.end();
    this.writer = undefined;
  }

  get lateWriteCount() {
    return this.lateWrites.length;
  }

  /** R2 applies the calls that the dead writer had already sent. */
  landLateWrites() {
    for (const land of this.lateWrites.splice(0)) land();
  }

  private write(request: Request): Promise<Response> {
    this.writer ??= this.startWriter();
    const { life, object } = this.writer;
    return life.orDeath(object.fetch(request));
  }

  private startWriter() {
    const life = new Life();
    const storage = {
      get: async (key: string) => (life.assertAlive(), structuredClone(this.storage.get(key))),
      put: async (key: string, value: unknown) =>
        this.crashable(life, () => void this.storage.set(key, structuredClone(value))),
      delete: async (key: string) => this.crashable(life, () => this.storage.delete(key)),
    };
    const state = { storage, abort: () => this.resetWriter() } as unknown as DurableObjectState;
    return { life, object: new SyncWrites(state, { ...this.env, NOTES: this.bucket(life) }) };
  }

  /** Runs one writer call, or ends the writer there when the crash plan says so. */
  private async crashable<T>(life: Life, op: () => T, isWrite = false): Promise<T> {
    life.assertAlive();
    if (!this.crashPlan || --this.crashPlan.at > 0) return op();
    const { mode } = this.crashPlan;
    this.crashPlan = undefined;
    if (mode === 'after') op();
    if (mode === 'late' && isWrite) this.lateWrites.push(op);
    this.resetWriter();
    throw new Error('The Durable Object was reset.');
  }

  private bucket(life?: Life, gate = this.gate): R2Bucket {
    const call = <T>(label: string, op: () => T, isWrite = false): Promise<T> =>
      gate(label, () => (life ? this.crashable(life, op, isWrite) : op()));
    const read = (key: string) => {
      const object = this.objects.get(key);
      if (!object) return null;
      const bytes = object.bytes.slice();
      return {
        key,
        size: bytes.length,
        httpEtag: object.etag,
        customMetadata: object.customMetadata,
        body: new Response(bytes).body,
        json: async () => JSON.parse(utf8.decode(bytes)),
        arrayBuffer: async () => bytes.buffer,
      };
    };
    return {
      get: (key: string) => call(`get ${key}`, () => read(key)),
      head: (key: string) => call(`head ${key}`, () => read(key)),
      put: async (key: string, value: BodyInit, options?: R2PutOptions) => {
        const bytes = new Uint8Array(await new Response(value).arrayBuffer());
        return call(`put ${key}`, () => {
          const condition = options?.onlyIf as Headers | undefined;
          const existing = this.objects.get(key);
          const allowed = !condition || (existing
            ? condition.get('if-match') === existing.etag
            : condition.get('if-none-match') === '*');
          if (!allowed) return null;
          // Like R2, equal bytes get an equal ETag.
          const etag = `"${new Bun.CryptoHasher('md5').update(bytes).digest('hex')}"`;
          this.objects.set(key, { bytes, etag, customMetadata: options?.customMetadata });
          return read(key);
        }, true);
      },
      delete: (keys: string | string[]) => call('delete', () => {
        for (const key of [keys].flat()) this.objects.delete(key);
      }, true),
      list: ({ prefix = '', cursor, limit = 1000 }: R2ListOptions) => call(`list ${prefix}`, () => {
        const keys = [...this.objects.keys()].sort()
          .filter((key) => key.startsWith(prefix) && (!cursor || key > cursor));
        const page = keys.slice(0, limit);
        return { objects: page.map(read), truncated: keys.length > limit, cursor: page.at(-1) };
      }),
    } as unknown as R2Bucket;
  }
}
