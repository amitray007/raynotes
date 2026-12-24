/**
 * Serves the simulated Worker over HTTP for the Dart client simulation:
 *
 *   bun test/sim/server.ts        # in worker/, port 8788 or PORT
 *
 * Each trial has its own bucket under `/<trial>/`. The client sends its simulated time in
 * `x-sim-now`, so edits, retention and server revisions share one clock.
 */
import { SimCloudflare, type CrashPlan } from './platform';

const trials = new Map<string, SimCloudflare>();
let now = 0;
Date.now = () => now;

function trial(name: string): SimCloudflare {
  const existing = trials.get(name);
  if (existing) return existing;
  const created = new SimCloudflare();
  trials.set(name, created);
  return created;
}

async function control(cloud: SimCloudflare, name: string, command: string, request: Request): Promise<Response> {
  switch (command) {
    case 'crash':
      cloud.crashOn(await request.json() as CrashPlan);
      break;
    case 'land':
      cloud.landLateWrites();
      break;
    case 'close':
      trials.delete(name);
      break;
    default:
      return new Response('unknown command', { status: 404 });
  }
  return new Response(null, { status: 204 });
}

const server = Bun.serve({
  port: Number(Bun.env.PORT ?? 8788),
  hostname: '127.0.0.1',
  maxRequestBodySize: 64 * 1024 * 1024,
  async fetch(request) {
    const url = new URL(request.url);
    const [, name = '', ...rest] = url.pathname.split('/');
    now = Number(request.headers.get('x-sim-now') ?? now);
    const cloud = trial(name);
    if (rest[0] === '_sim') return control(cloud, name, rest[1] ?? '', request);
    url.pathname = `/${rest.join('/')}`;
    const body = request.body ? await request.arrayBuffer() : undefined;
    return cloud.fetch(new Request(url, { method: request.method, headers: request.headers, body }));
  },
});

console.log(`Simulated sync Worker on http://127.0.0.1:${server.port}`);
