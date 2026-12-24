# Raynotes sync Worker

See the [sync setup](../README.md#sync) for deployment and app configuration.

## Sync protocol 4

Use `X-Raynotes-Protocol: 4` for push, pull, and password rotation. Older clients get
`426` with an update message. `/health` and `/v1/health` both report protocol 4.

Use the sync bearer token on all blob requests. Send up to 500 lowercase SHA-256 IDs
to `POST /v4/blobs/missing` as `{"ids":[...]}`. Upload each missing blob with
`PUT /v4/blobs/<id>` (up to 25,000,000 bytes, success `204`). The Worker verifies
the SHA-256 before R2 can publish the object. It streams uploads with a known length
and buffers up to the size limit when the length is unknown. Download with
`GET /v4/blobs/<id>`. The response includes an ETag and private, immutable caching.

## Remove old locked-note bodies from R2

Switch all traffic to this Worker version and let requests from the previous version finish.
Run the following in Bash with `SYNC_URL` set to the deployed Worker address and
`SYNC_TOKEN` set to its bearer token. The command requires `curl` and `jq`.

```bash
(
  set -euo pipefail
  cursor=''
  while :; do
    page=$(curl --fail-with-body --silent --show-error --retry 4 \
      --get --request POST \
      --header @- \
      --data-urlencode "cursor=$cursor" \
      "${SYNC_URL%/}/v3/maintenance/scrub-locked" <<<"Authorization: Bearer ${SYNC_TOKEN}")
    jq -e 'select(has("cursor"))' <<<"$page"
    cursor=$(jq -r '.cursor // empty' <<<"$page")
    [[ -n "$cursor" ]] || break
  done
)
```

The last page returns `"cursor": null`. The sweep replaces any old clear note body with
the locked title and keeps the encrypted content and sync revision. It also removes
abandoned legacy batch objects after settling any active batch. Run the command again
from the start if it stops or if a prior Worker still had writes in flight.

## Recover from a lock conflict on Raynotes v0.3.0

If Sync reports `Sync server error 409.`, update the app in place on the affected device
to a release that supports sync protocol 3. Keep the local app data, the Worker address,
and the token. On web, load the updated app at the same origin and keep its site data.

Run **Sync Now**. The updated client uploads the other queued changes and keeps conflicting
local changes on the device. Check **Note Lock → Recover Locked Notes** for sealed drafts
and check the notes list for local copies of rejected clear edits.

## Simulation tests

These tests run sync under bad conditions: repeated and lost requests, crashes, wrong clocks, and
several devices at once. They need [Bun](https://bun.sh) and never contact a deployed Worker.

`npm run test:sim` drives the Worker with [tear](https://github.com/anomalyco/tear). R2 and the
Durable Object runtime are stand-ins in `test/sim/platform.ts`, because tear does not support R2.
A failure prints its shortest steps and a replay command. Known bugs are skipped and counted as
`masked`; add `-- --masks run` to see them fail.

The app's own sync engine runs against the same Worker code:

```bash
npm run sim:server
# In another terminal, at the repository root:
RAYNOTES_SIM_URL=http://127.0.0.1:8788 flutter test test/integration/sync_simulation_test.dart
```

Set `RAYNOTES_SIM_RUNS` and `RAYNOTES_SIM_SEED` to search further. To replay a failure, pass its
steps, for example
`RAYNOTES_SIM_STEPS='A create; A sync; A switchServer !killAtCommit@2'`. The step and fault names
are in `test/support/sync_simulation/step.dart`.
