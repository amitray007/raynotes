import { BadRequest, isObject } from './sync';

const BLOB_ID = /^[0-9a-f]{64}$/;
const MAX_MISSING_IDS = 500;
const MAX_BLOB_BYTES = 25_000_000;
const R2_CONNECTIONS = 6;

export class BlobTooLarge extends Error {
  constructor() {
    super('Blob exceeds 25 MB.');
  }
}

function isBlobId(value: unknown): value is string {
  return typeof value === 'string' && value.length === 64 && BLOB_ID.test(value);
}

function blobKey(id: string): string {
  if (!isBlobId(id)) throw new BadRequest('Invalid blob ID.');
  return 'blobs/' + id;
}

export async function missingBlobIds(request: Request, bucket: R2Bucket): Promise<string[]> {
  const body = await request.json().catch(() => null);
  if (!isObject(body) || !Array.isArray(body.ids) ||
      body.ids.length > MAX_MISSING_IDS || !body.ids.every(isBlobId)) {
    throw new BadRequest('Expected up to 500 lowercase SHA-256 blob IDs.');
  }
  const ids = [...new Set<string>(body.ids)];
  const missing: string[] = [];
  for (let start = 0; start < ids.length; start += R2_CONNECTIONS) {
    const batch = ids.slice(start, start + R2_CONNECTIONS);
    const objects = await Promise.all(batch.map((id) => bucket.head(blobKey(id))));
    missing.push(...batch.filter((_, index) => objects[index] === null));
  }
  return missing;
}

export function downloadBlob(bucket: R2Bucket, id: string): Promise<R2ObjectBody | null> {
  return bucket.get(blobKey(id));
}

export async function uploadBlob(request: Request, bucket: R2Bucket, id: string): Promise<void> {
  const key = blobKey(id);
  const header = request.headers.get('content-length');
  if (header !== null && !/^\d+$/.test(header)) throw new BadRequest('Invalid Content-Length.');
  const length = header === null ? undefined : Number(header);
  if (length !== undefined && length > MAX_BLOB_BYTES) throw new BlobTooLarge();
  const { body } = request;
  if (!body && length) throw new BadRequest('Blob body length differs from Content-Length.');
  if (await bucket.head(key)) {
    if (length === undefined && body) {
      await body.pipeThrough(limitBody(length)).pipeTo(new WritableStream());
    }
    return;
  }

  const options = { onlyIf: new Headers({ 'if-none-match': '*' }) };
  if (body && length !== undefined && length > 0 && typeof crypto.DigestStream === 'function' &&
      typeof FixedLengthStream === 'function') {
    await streamBlob(body, length, bucket, key, id, options);
    return;
  }

  const bytes = await new Response(body?.pipeThrough(limitBody(length))).arrayBuffer();
  verifyDigest(id, await crypto.subtle.digest('SHA-256', bytes));
  await bucket.put(key, bytes, options);
}

function limitBody(length: number | undefined): TransformStream<Uint8Array, Uint8Array> {
  let size = 0;
  return new TransformStream({
    transform(chunk, controller) {
      size += chunk.byteLength;
      if (size > MAX_BLOB_BYTES) throw new BlobTooLarge();
      if (length !== undefined && size > length) {
        throw new BadRequest('Blob body length differs from Content-Length.');
      }
      if (chunk.byteLength) controller.enqueue(chunk);
    },
    flush() {
      if (length !== undefined && size !== length) {
        throw new BadRequest('Blob body length differs from Content-Length.');
      }
    },
  });
}

function verifyDigest(id: string, digest: ArrayBuffer): void {
  const actual = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
  if (actual !== id) throw new BadRequest('Blob SHA-256 does not match its ID.');
}

async function streamBlob(
  body: ReadableStream<Uint8Array>, length: number, bucket: R2Bucket, key: string, id: string,
  options: R2PutOptions,
): Promise<void> {
  const output = new FixedLengthStream(length);
  const digest = new crypto.DigestStream('SHA-256');
  const hash = digest.getWriter();
  void digest.digest.catch(() => {});
  let finalByte: Uint8Array | undefined;
  const verify = new TransformStream<Uint8Array, Uint8Array>({
    async transform(chunk, controller) {
      await hash.write(chunk);
      if (finalByte) controller.enqueue(finalByte);
      if (chunk.byteLength > 1) controller.enqueue(chunk.subarray(0, -1));
      finalByte = chunk.slice(-1);
    },
    async flush(controller) {
      await hash.close();
      verifyDigest(id, await digest.digest);
      // R2 cannot commit until it receives all of the bytes.
      if (finalByte) controller.enqueue(finalByte);
    },
  });
  const stop = new AbortController();
  const pipeOptions = { signal: stop.signal };
  const copy = body.pipeThrough(limitBody(length), pipeOptions)
    .pipeThrough(verify, pipeOptions)
    .pipeTo(output.writable, pipeOptions);
  try {
    const write = bucket.put(key, output.readable, options);
    // A concurrent conditional PUT can finish before consuming this stream.
    await Promise.race([write, copy.then(() => write)]);
  } finally {
    stop.abort();
    await hash.abort().catch(() => {});
  }
}
