import { describe, expect, it, vi } from 'vitest';
import worker, { type Env } from '../src/index';

const HELLO_ID = '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';
const EMPTY_ID = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
const path = (id: string) => '/v4/blobs/' + id;
const key = (id: string) => 'blobs/' + id;

function setup() {
  const objects = new Map<string, ArrayBuffer>();
  const head = vi.fn(async (key: string) => objects.has(key) ? {} : null);
  const get = vi.fn(async (key: string) => {
    const bytes = objects.get(key);
    return bytes ? { body: new Response(bytes).body, httpEtag: '"stored-etag"' } : null;
  });
  const put = vi.fn(async (key: string, bytes: ArrayBuffer, options: R2PutOptions) => {
    if ((options.onlyIf as Headers).get('if-none-match') === '*' && objects.has(key)) return null;
    objects.set(key, bytes);
    return {};
  });
  const env = { NOTES: { head, get, put }, SYNC_TOKEN: 'secret' } as unknown as Env;
  const call = (url: string, init: RequestInit = {}, token = 'secret') => {
    const headers = new Headers(init.headers);
    headers.set('authorization', 'Bearer ' + token);
    headers.set('origin', 'https://notes.example');
    return worker.fetch(new Request('https://sync.test' + url, { ...init, headers }), env);
  };
  const missing = (ids: unknown[]) => call(path('missing'), {
    method: 'POST', body: JSON.stringify({ ids }),
  });
  const upload = (id: string, body?: BodyInit, headers?: HeadersInit) =>
    call(path(id), { method: 'PUT', body, headers });
  return { call, missing, upload, head, get, put, objects, env };
}

describe('blob routes', () => {
  it('uploads a blob at its hash and downloads the same bytes with cache headers and an ETag', async () => {
    const { upload, call, put } = setup();
    expect((await call(path(HELLO_ID))).status).toBe(404);
    expect((await upload(HELLO_ID, 'hello')).status).toBe(204);
    expect(put.mock.calls[0]?.[0]).toBe(key(HELLO_ID));
    const response = await call(path(HELLO_ID));
    expect(response.status).toBe(200);
    expect(response.headers.get('cache-control')).toBe('private, max-age=31536000, immutable');
    expect(response.headers.get('content-type')).toBe('application/octet-stream');
    expect(response.headers.get('etag')).toBe('"stored-etag"');
    expect(response.headers.get('access-control-expose-headers')).toBe('etag');
    expect(await response.text()).toBe('hello');
  });

  it('stores an empty blob and treats its re-upload as success', async () => {
    const { upload, call, put } = setup();
    expect((await upload(EMPTY_ID, undefined, { 'content-length': '0' })).status).toBe(204);
    expect((await upload(EMPTY_ID)).status).toBe(204);
    const response = await call(path(EMPTY_ID));
    expect(response.status).toBe(200);
    expect((await response.arrayBuffer()).byteLength).toBe(0);
    expect(put).toHaveBeenCalledTimes(1);
  });

  it('rejects a mismatch without leaving an object and accepts a later valid upload', async () => {
    const { call, upload, put } = setup();
    expect((await upload(HELLO_ID, 'hello!')).status).toBe(400);
    expect((await call(path(HELLO_ID))).status).toBe(404);
    expect(put).not.toHaveBeenCalled();
    expect((await upload(HELLO_ID, 'hello')).status).toBe(204);
    expect((await upload(HELLO_ID, 'hello')).status).toBe(204);
    expect(put).toHaveBeenCalledTimes(1);
  });

  it('rejects declared and unannounced uploads over 25 MB', async () => {
    const { call, upload, head, put } = setup();
    expect((await upload(HELLO_ID, 'hello', { 'content-length': '25000001' })).status).toBe(413);
    expect(head).not.toHaveBeenCalled();
    const oversized = new Uint8Array(25_000_001);
    expect((await upload(HELLO_ID, oversized)).status).toBe(413);
    expect(put).not.toHaveBeenCalled();
    expect((await call(path(HELLO_ID))).status).toBe(404);
    expect((await upload(HELLO_ID, 'hello')).status).toBe(204);
    expect((await upload(HELLO_ID, oversized)).status).toBe(413);
    expect(put).toHaveBeenCalledTimes(1);
  });

  it('returns absent IDs in order, accepts 500 IDs, and rejects 501 before accessing R2', async () => {
    const { head, missing, objects } = setup();
    const ids = Array.from({ length: 501 }, (_, i) => i.toString(16).padStart(64, '0'));
    objects.set(key(ids[0]!), new ArrayBuffer(0));
    objects.set(key(ids[499]!), new ArrayBuffer(0));
    const response = await missing(ids.slice(0, 500));
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ missing: ids.slice(1, 499) });
    expect(head).toHaveBeenCalledTimes(500);
    expect((await missing(ids)).status).toBe(400);
    expect(head).toHaveBeenCalledTimes(500);
    expect(await (await missing([])).json()).toEqual({ missing: [] });
    expect(await (await missing([HELLO_ID, HELLO_ID, ids[0]!])).json()).toEqual({ missing: [HELLO_ID] });
  });

  it('validates every ID before reading R2', async () => {
    const { call, missing, upload, head, get } = setup();
    for (const id of [HELLO_ID.toUpperCase(), HELLO_ID.slice(1), 'g'.repeat(64), HELLO_ID + '\n']) {
      expect((await missing([HELLO_ID, id])).status).toBe(400);
    }
    for (const id of [HELLO_ID.toUpperCase(), HELLO_ID.slice(1), HELLO_ID + '/nested']) {
      expect((await upload(id, 'hello')).status).toBe(400);
      expect((await call(path(id))).status).toBe(400);
    }
    expect((await call(path('missing'), { method: 'POST', body: '{}' })).status).toBe(400);
    expect((await call(path('missing'), { method: 'POST', body: '{' })).status).toBe(400);
    expect(head).not.toHaveBeenCalled();
    expect(get).not.toHaveBeenCalled();
  });

  it('authenticates all blob routes before accessing R2', async () => {
    const { call, head, get, put } = setup();
    expect((await call(path('missing'), { method: 'POST' }, 'wrong')).status).toBe(401);
    expect((await call(path(HELLO_ID), { method: 'PUT' }, 'wrong')).status).toBe(401);
    expect((await call(path(HELLO_ID), {}, 'wrong')).status).toBe(401);
    expect(head).not.toHaveBeenCalled();
    expect(get).not.toHaveBeenCalled();
    expect(put).not.toHaveBeenCalled();
  });

  it('allows browser PUT and the protocol header in preflight', async () => {
    const { env } = setup();
    const response = await worker.fetch(new Request('https://sync.test' + path(HELLO_ID), {
      method: 'OPTIONS',
      headers: { origin: 'https://notes.example' },
    }), env);
    expect(response.status).toBe(204);
    expect(response.headers.get('access-control-allow-methods')).toContain('PUT');
    expect(response.headers.get('access-control-allow-headers')).toContain('x-raynotes-protocol');
  });
});
