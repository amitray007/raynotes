import { BlobTooLarge, downloadBlob, missingBlobIds, uploadBlob } from './blobs';
import { R2RecordStore } from './r2_store';
import { rotate } from './rotation';
import { BadRequest, LegacyLockConflict, parsePush, PROTOCOL_VERSION, pull, push, RotationConflict, WriteConflict, type RecordStore } from './sync';

export interface Env {
  NOTES: R2Bucket;
  SYNC_TOKEN: string;
  SYNC_WRITES: DurableObjectNamespace;
  /** Comma-separated origins allowed to call from a browser, or "*". */
  ALLOWED_ORIGINS?: string;
}

export default {
  async fetch(request: Request, env: Env) {
    const path = new URL(request.url).pathname;
    if (isWrite(request.method, path) && !requiresUpdate(request, path)) {
      try {
        return await env.SYNC_WRITES.get(env.SYNC_WRITES.idFromName('raynotes')).fetch(request);
      } catch {
        return retryPush(request, env);
      }
    }
    return handle(request, env, new R2RecordStore(env.NOTES));
  },
} satisfies ExportedHandler<Env>;

const SCRUB_PATH = '/v3/maintenance/scrub-locked';
const BLOB_PATH = '/v4/blobs/';
const PROTOCOL_HEADER = 'x-raynotes-protocol';
const PUSH_TIMEOUT_MS = 20_000;

// One queue per bucket keeps the password check stable across R2 writes.
export class SyncWrites {
  private tail = Promise.resolve();

  constructor(private readonly state: DurableObjectState, private readonly env: Env) {}

  async fetch(request: Request): Promise<Response> {
    let started = false;
    let expired = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const timeout = new Promise<Response>((resolve) => {
      timer = setTimeout(() => {
        expired = true;
        // Reset the writer before another request can run alongside the stalled one.
        if (started) this.state.abort('Raynotes sync push timed out');
        resolve(retryPush(request, this.env));
      }, PUSH_TIMEOUT_MS);
    });
    const write = this.tail.then(() => {
      if (expired) return retryPush(request, this.env);
      started = true;
      return handle(request, this.env, new R2RecordStore(this.env.NOTES, this.state.storage));
    });
    this.tail = write.then(() => {}, () => {});
    try {
      return await Promise.race([write, timeout]);
    } finally {
      clearTimeout(timer ?? null);
    }
  }
}

function isSyncWrite(method: string, path: string): boolean {
  return method === 'POST' && (path === '/v1/push' || path === '/v2/push' || path === '/v3/rotate');
}

function isWrite(method: string, path: string): boolean {
  return isSyncWrite(method, path) || (method === 'POST' && path === SCRUB_PATH);
}

function requiresUpdate(request: Request, path: string): boolean {
  return request.headers.get(PROTOCOL_HEADER) !== String(PROTOCOL_VERSION) &&
    (isSyncWrite(request.method, path) || (request.method === 'GET' && path === '/v1/pull'));
}

function retryPush(request: Request, env: Env): Response {
  return json({ error: 'Sync push can be retried' }, 503, {
    ...corsHeaders(request, env),
    'retry-after': '1',
  });
}

export async function handle(request: Request, env: Env, store: RecordStore): Promise<Response> {
  const cors = corsHeaders(request, env);
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  const url = new URL(request.url);
  if (url.pathname === '/health' || url.pathname === '/v1/health') {
    return json({ ok: true, protocolVersion: PROTOCOL_VERSION }, 200, cors);
  }
  if (!(await authorized(request, env))) return json({ error: 'unauthorized' }, 401, cors);
  if (requiresUpdate(request, url.pathname)) {
    return json({ error: 'Update Raynotes to keep syncing.' }, 426, cors);
  }
  try {
    if (request.method === 'POST' && url.pathname === BLOB_PATH + 'missing') {
      return json({ missing: await missingBlobIds(request, env.NOTES) }, 200, cors);
    }
    if (url.pathname.startsWith(BLOB_PATH)) {
      const id = url.pathname.slice(BLOB_PATH.length);
      if (request.method === 'PUT') {
        await uploadBlob(request, env.NOTES, id);
        return new Response(null, { status: 204, headers: cors });
      }
      if (request.method === 'GET') {
        const object = await downloadBlob(env.NOTES, id);
        if (!object) return json({ error: 'not found' }, 404, cors);
        return new Response(object.body, {
          headers: {
            ...cors,
            'content-type': 'application/octet-stream',
            'cache-control': 'private, max-age=31536000, immutable',
            etag: object.httpEtag,
          },
        });
      }
    }
    if (request.method === 'GET' && url.pathname === '/v1/pull') {
      const since = url.searchParams.get('since') ?? '';
      const rewind = url.searchParams.get('rewind') === '1';
      const includePasswordCheck = url.searchParams.get('lock') === '1';
      return json(await pull(store, since, rewind, includePasswordCheck), 200, cors);
    }
    if (request.method === 'POST' && url.pathname === SCRUB_PATH && store.scrubLegacyPage) {
      await store.prepareWrite?.();
      return json(await store.scrubLegacyPage(url.searchParams.get('cursor') ?? ''), 200, cors);
    }
    if (isWrite(request.method, url.pathname)) {
      const body = await request.json().catch(() => null);
      await store.prepareWrite?.();
      if (url.pathname === '/v3/rotate') {
        await rotate(store, body, Date.now);
        return json({ ok: true }, 200, cors);
      }
      const result = await push(store, parsePush(body), Date.now, {
        legacy: url.pathname === '/v1/push',
      });
      return json(result, 200, cors);
    }
    return json({ error: 'not found' }, 404, cors);
  } catch (error) {
    if (error instanceof RotationConflict || error instanceof LegacyLockConflict) return json({ error: error.message }, 409, cors);
    if (error instanceof BlobTooLarge) return json({ error: error.message }, 413, cors);
    if (error instanceof BadRequest) return json({ error: error.message }, 400, cors);
    if (error instanceof WriteConflict) return retryPush(request, env);
    throw error;
  }
}

async function authorized(request: Request, env: Env): Promise<boolean> {
  const header = request.headers.get('authorization') ?? '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  if (!env.SYNC_TOKEN || !token) return false;
  const encoder = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest('SHA-256', encoder.encode(token)),
    crypto.subtle.digest('SHA-256', encoder.encode(env.SYNC_TOKEN)),
  ]);
  return constantTimeEqual(new Uint8Array(a), new Uint8Array(b));
}

/** Compares equal-length digests without stopping at the first difference. */
function constantTimeEqual(a: Uint8Array, b: Uint8Array): boolean {
  let diff = a.length ^ b.length;
  for (let i = 0; i < a.length; i++) diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  return diff === 0;
}

function corsHeaders(request: Request, env: Env): Record<string, string> {
  const origin = request.headers.get('origin');
  const allowed = (env.ALLOWED_ORIGINS ?? '*').split(',').map((o) => o.trim());
  if (!origin || !(allowed.includes('*') || allowed.includes(origin))) return {};
  return {
    'access-control-allow-origin': origin,
    'access-control-allow-methods': 'GET, POST, PUT, OPTIONS',
    'access-control-allow-headers': `authorization, content-type, ${PROTOCOL_HEADER}`,
    'access-control-expose-headers': 'etag',
    'access-control-max-age': '86400',
    vary: 'origin',
  };
}

function json(body: unknown, status: number, headers: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...headers, 'content-type': 'application/json' },
  });
}
