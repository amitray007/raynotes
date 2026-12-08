import { R2RecordStore } from './r2_store';
import { BadRequest, parsePush, pull, push, type RecordStore } from './sync';

export interface Env {
  NOTES: R2Bucket;
  SYNC_TOKEN: string;
  SYNC_WRITES: DurableObjectNamespace;
  /** Comma-separated origins allowed to call from a browser, or "*". */
  ALLOWED_ORIGINS?: string;
}

export default {
  async fetch(request: Request, env: Env) {
    if (request.method === 'POST' && new URL(request.url).pathname === '/v1/push') {
      return env.SYNC_WRITES.get(env.SYNC_WRITES.idFromName('raynotes')).fetch(request);
    }
    return handle(request, env, new R2RecordStore(env.NOTES));
  },
} satisfies ExportedHandler<Env>;

// One queue per bucket keeps the password check stable across R2 writes.
export class SyncWrites {
  private tail = Promise.resolve();

  constructor(private readonly state: DurableObjectState, private readonly env: Env) {}

  fetch(request: Request): Promise<Response> {
    const write = this.tail.then(() => handle(request, this.env, new R2RecordStore(this.env.NOTES)));
    this.tail = write.then(() => {}, () => {});
    this.state.waitUntil(this.tail);
    return write;
  }
}

export async function handle(request: Request, env: Env, store: RecordStore): Promise<Response> {
  const cors = corsHeaders(request, env);
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  const url = new URL(request.url);
  if (url.pathname === '/v1/health') return json({ ok: true }, 200, cors);
  if (!(await authorized(request, env))) return json({ error: 'unauthorized' }, 401, cors);
  try {
    if (request.method === 'GET' && url.pathname === '/v1/pull') {
      const since = url.searchParams.get('since') ?? '';
      const rewind = url.searchParams.get('rewind') === '1';
      const includePasswordCheck = url.searchParams.get('lock') === '1';
      return json(await pull(store, since, rewind, includePasswordCheck), 200, cors);
    }
    if (request.method === 'POST' && url.pathname === '/v1/push') {
      const records = parsePush(await request.json().catch(() => null));
      return json(await push(store, records, Date.now), 200, cors);
    }
    return json({ error: 'not found' }, 404, cors);
  } catch (error) {
    if (error instanceof BadRequest) return json({ error: error.message }, 400, cors);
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
    'access-control-allow-methods': 'GET, POST, OPTIONS',
    'access-control-allow-headers': 'authorization, content-type',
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
