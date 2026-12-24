/**
 * A reader follows the server while the Worker's clock drifts inside the window that
 * `CLOCK_SKEW_MS` promises to cover, with more records than fit on one page.
 */
import { assert, choice, host, knownBug, test, type Choice } from '@anomaly/tear/mbt';
import { CLOCK_SKEW_MS, PAGE_SIZE } from '../../src/sync';
import { SimulatedApp, type Reply } from './simulated_app';

type Act =
  | { op: 'push'; from: number; count: number; at: number }
  | { op: 'sync' }
  | { op: 'clock'; ms: number };
type State = { at: number; sent: Record<string, number>; pushes: number; drift: number };

class App extends SimulatedApp {
  private cursor = '';
  readonly seen: Record<string, number> = {};

  async sync(): Promise<Reply> {
    let cursor = this.cursor;
    for (let first = true; ; first = false) {
      const { status, body } = await this.send(
        'GET', `/v1/pull?since=${encodeURIComponent(cursor)}${first ? '&rewind=1' : ''}`);
      if (status !== 200) return { status, body: null };
      for (const { key, updatedAt } of body.records) this.seen[key] = Math.max(this.seen[key] ?? 0, updatedAt);
      cursor = body.cursor;
      if (!body.hasMore) break;
    }
    this.cursor = cursor;
    return { status: 200, body: { ...this.seen } };
  }
}

const reader = host<App, Act, Reply>({
  open: () => new App(),
  scheduler: (app) => app.sched,
  act: (app, action) => app.sched.run(async () => {
    app.moveClock(1);
    switch (action.op) {
      case 'push': return app.post('/v2/push', {
        records: Array.from({ length: action.count }, (_, i) => {
          const id = String(action.from + i).padStart(4, '0');
          return { key: `note/${id}`, updatedAt: action.at, data: { id, title: id } };
        }),
      });
      case 'sync': return app.sync();
      case 'clock': app.moveClock(action.ms); return { status: 200, body: null };
    }
  }),
});

const HALF_WINDOW = CLOCK_SKEW_MS / 2;

export default test<Act, State, { reader: typeof reader }>({
  id: 'catch-up',
  description: 'A reader follows a server whose clock drifts within the promised window',
  maxSteps: 12,
  hosts: { reader },
  state: () => ({ at: 1, sent: {}, pushes: 0, drift: 0 }),

  choices(w): Choice<Act>[] {
    const { at, pushes, drift } = w.state;
    // A library's first upload fills a page, or leaves room on it.
    if (!pushes) {
      return [PAGE_SIZE, 5].map((count) => choice<Act>({ op: 'push', from: 0, count, at }));
    }
    return [
      choice<Act>({ op: 'push', from: 9000 + pushes, count: 1, at }, 3),
      choice<Act>({ op: 'sync' }, 4),
      ...(drift === 0 ? [choice<Act>({ op: 'clock', ms: -HALF_WINDOW })] : []),
      choice<Act>({ op: 'clock', ms: HALF_WINDOW + 1000 }, 2),
    ];
  },

  act(w, action) {
    const { state } = w;
    if (action.op === 'push') {
      state.pushes++;
      state.at++;
      for (let i = 0; i < action.count; i++) state.sent[String(action.from + i).padStart(4, '0')] = action.at;
    }
    if (action.op === 'clock') state.drift = Math.min(0, state.drift + action.ms);
    w.hosts.reader.send(action);
  },

  reply(w, sent, reply) {
    const { status, body } = reply as Reply;
    assert(status === 200, 'request-succeeds', `answered ${status}`);
    if ((sent.action as Act).op !== 'sync') return;
    const unseen = Object.entries(w.state.sent).filter(([id, at]) => (body[`note/${id}`] ?? 0) < at);
    if (unseen.length && Object.keys(w.state.sent).length > PAGE_SIZE) {
      knownBug('rewind-window-longer-than-a-page');
    }
    assert(!unseen.length, 'late-record-delivered', unseen.join('; '));
  },
});
