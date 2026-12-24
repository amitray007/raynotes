/**
 * Photo and file uploads in any order: repeated, cut short, sent under a wrong ID, two at a time.
 * Bun has no `crypto.DigestStream`, so this drives the buffered upload path of `src/blobs.ts`.
 */
import { assert, choice, host, test, type Choice } from '@anomaly/tear/mbt';
import { SimulatedApp, type Reply } from './simulated_app';

const sha256 = (data: Uint8Array | string) => new Bun.CryptoHasher('sha256').update(data).digest('hex');
const FILES = ['', 'photo', 'a longer scan of a page'];
const IDS = FILES.map((file) => sha256(file));

type Act =
  | { op: 'upload'; id: string; bytes: string; length: number }
  | { op: 'missing'; ids: string[] }
  | { op: 'download'; id: string };
/** The hash of the bytes that R2 holds for each blob ID. */
type Snapshot = Record<string, string>;
type State = { uploaded: string[]; storedBefore: string[]; reportedPresent: string[] };

const storedId = (path: string) => path.slice('blobs/'.length);

const blobs = host<SimulatedApp, Act, Reply, Snapshot>({
  open: () => new SimulatedApp(),
  scheduler: (app) => app.sched,
  observe: (app) => Object.fromEntries(
    [...app.cloud.objects].map(([path, { bytes }]) => [storedId(path), sha256(bytes)])),
  act: (app, action) => app.sched.run(async () => {
    switch (action.op) {
      case 'upload':
        return app.send('PUT', `/v4/blobs/${action.id}`, action.bytes, { 'content-length': String(action.length) });
      case 'missing':
        return app.post('/v4/blobs/missing', { ids: action.ids });
      case 'download': {
        const response = await app.cloud.fetch(new Request(`https://sync.test/v4/blobs/${action.id}`, {
          headers: { authorization: 'Bearer simulated-token' },
        }));
        const bytes = new Uint8Array(await response.arrayBuffer());
        return { status: response.status, body: response.status === 200 ? sha256(bytes) : null };
      }
    }
  }),
});

export default test<Act, State, { blobs: typeof blobs }>({
  id: 'blob-worker',
  description: 'Uploads, repeats and damaged uploads against the real blob routes',
  maxSteps: 12,
  concurrency: 2,
  hosts: { blobs },
  state: () => ({ uploaded: [], storedBefore: [], reportedPresent: [] }),

  choices: (): Choice<Act>[] => [
    ...FILES.flatMap((bytes, i) => {
      const id = IDS[i]!;
      return [
        choice<Act>({ op: 'upload', id, bytes, length: bytes.length }, 3),
        choice<Act>({ op: 'download', id }),
        ...(bytes ? [
          choice<Act>({ op: 'upload', id, bytes: bytes.slice(1), length: bytes.length }),
          choice<Act>({ op: 'upload', id, bytes: bytes.toUpperCase(), length: bytes.length }),
        ] : []),
      ];
    }),
    choice<Act>({ op: 'missing', ids: IDS }, 2),
  ],

  act(w, action) {
    w.state.storedBefore = Object.keys(w.snapshots.blobs ?? {});
    w.hosts.blobs.send(action);
  },

  reply(w, sent, reply) {
    const action = sent.action as Act;
    const { status, body } = reply as Reply;
    if (action.op === 'upload') {
      const intact = sha256(action.bytes) === action.id;
      assert(!intact || status === 204, 'intact-upload-accepted', `answered ${status}`);
      // The Worker can skip the body when it already holds the blob.
      if (status === 204) w.state.uploaded.push(action.id);
    }
    if (action.op === 'download' && status === 200) {
      assert(body === action.id, 'download-matches-id', `${action.id} returned ${body}`);
    }
    if (action.op === 'missing') {
      const wrong = (body.missing as string[]).filter((id) => w.state.storedBefore.includes(id));
      assert(!wrong.length, 'stored-blob-not-missing', wrong.join());
      w.state.reportedPresent.push(...IDS.filter((id) => !body.missing.includes(id)));
    }
  },

  check(w) {
    const stored = w.snapshots.blobs ?? {};
    for (const [id, hash] of Object.entries(stored)) {
      assert(id === hash, 'stored-blob-matches-id', `${id} holds ${hash}`);
    }
    for (const id of w.state.uploaded) assert(id in stored, 'accepted-upload-kept', id);
    for (const id of w.state.reportedPresent) assert(id in stored, 'absent-blob-reported-missing', id);
  },
});
