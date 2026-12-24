/** The Worker with the choices that make it nondeterministic handed to tear. */
import { TaskHostScheduler } from '@anomaly/tear/host';
import { SimCloudflare, TOKEN } from './platform';

// WebCrypto runs on another thread, which would make a replay depend on the machine.
Object.defineProperty(crypto.subtle, 'digest', {
  value: async (_algorithm: string, data: ArrayBuffer | Uint8Array) =>
    new Bun.CryptoHasher('sha256').update(new Uint8Array(data as ArrayBuffer)).digest().slice().buffer,
});

export type Reply = { status: number; body: any };

export class SimulatedApp {
  readonly sched = new TaskHostScheduler();
  readonly cloud = new SimCloudflare((label, op) => this.sched.defer(label, op));
  private ms = 1_000_000;

  /** Moves the Worker's clock. Two of Cloudflare's machines can disagree, so it can go back. */
  moveClock(ms: number) {
    this.ms += ms;
    // tear installs its own Date.now after this module loads, so take it back for each action.
    Date.now = () => this.ms;
  }

  async send(method: string, path: string, body?: BodyInit, headers: Record<string, string> = {}): Promise<Reply> {
    const response = await this.cloud.fetch(new Request(`https://sync.test${path}`, {
      method, body, headers: { authorization: `Bearer ${TOKEN}`, 'x-raynotes-protocol': '4', ...headers },
    }));
    const text = await response.text();
    return { status: response.status, body: text && JSON.parse(text) };
  }

  post(path: string, body: unknown): Promise<Reply> {
    return this.send('POST', path, JSON.stringify(body));
  }
}
