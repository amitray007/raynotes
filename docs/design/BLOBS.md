# Blob store: photos and files outside note documents

## Problem

Photos, scans, recordings and file attachments live inside the note document as base64.
Sembast keeps the whole database as one JSON file and loads it at startup, and every
autosave rewrites the full document. Measured on v0.4.3 (perf audit, 2026-12-09):

- 2,000 notes with 200 photos of 300 KB: 84 MB database, 9.5 s cold start, 6.4 s of it in
  `openNotesDatabase`.
- One note with three 500 KB photos: each autosave appended 2 MB, sembast compacted every
  third save, and saves took 72-116 ms while compacting.

## Decision

Binary data moves to a content-addressed blob store. Documents keep a short reference.

### Reference format

`rnblob:<sha256 hex of the bytes>` replaces the base64 string in every place that holds
one today:

| Place | Field |
| --- | --- |
| Image block | `image.data.url` |
| File, scan, recording | `attachment.data.bytes` (`name` and `size` stay) |
| Cover | `document.data.raynotesPageCover` |
| Page background | `document.data.raynotesPageBackgroundPhoto.source` and `.blurred` |

All readers go through one resolver, `BinaryRef` in `lib/data/blobs/`, which accepts a blob
reference, raw base64, or a `data:` URL. Old documents keep working without migration.

### Local storage

`BlobStore` with two backends behind one interface (`put(bytes) -> ref`, `get(ref)`,
`has(ref)`, `delete(ref)`, `list()`):

- Android: files under `<application support>/blobs/<id>`, written to a temp file and
  renamed, so a crash never leaves a partial blob.
- Web: an IndexedDB object store through `idb_shim` (already used by `sembast_web`), in its
  own database so sembast never loads blob bytes.

`put` hashes the bytes; equal content is stored once.

### Locked notes

A locked note's document stays sealed as one payload with its binary data inline. Locking a
note resolves its references into the document before sealing; unlocking extracts them
again. Locked notes are rare, and this keeps every locked byte under the note key with no
second encryption scheme. The clear blobs of a note that becomes locked are removed by
garbage collection once nothing else references them.

An offline device can add a photo while another device locks the note. Sync may upload that
photo before the server rejects the stale clear edit. The unreferenced blob stays in the
owner's private, token-protected R2 bucket until a future server sweep.

### Sync (protocol 4)

New Worker routes, all behind the existing bearer token:

| Route | Use |
| --- | --- |
| `POST /v4/blobs/missing` `{ids: [...]}` | Returns the ids R2 does not hold (max 500 per call). |
| `PUT /v4/blobs/<id>` | Stores the body at R2 `blobs/<id>`. The Worker checks the sha256 and rejects a mismatch. Max 25 MB. |
| `GET /v4/blobs/<id>` | Returns the bytes, `Cache-Control: private, max-age=31536000, immutable`. |

`/health` reports protocol 4. Push and pull require the header `X-Raynotes-Protocol: 4`;
without it they return 426, so a client that cannot read blob references stops syncing and
asks for an update instead of spreading broken images.

Client order: before a push, collect the references in the outgoing records, ask which are
missing, upload those, then push the records. After a pull, queue downloads for referenced
blobs that are not local (the queue is persisted in the meta store), and fetch them in the
background. A blob that is needed on screen before its download finishes is fetched on
demand; until then the view shows a placeholder.

### Backups

`.raynotes` version 4 adds `blobs: {id: base64}` for every referenced blob, so a backup stays
self-contained and restores offline. Restore writes blobs before rows. Version 3 files still
restore.

### Migration

After the first frame, a resumable job writes local blobs, replaces inline data with references,
and compacts the database. It keeps each note's edit time and sync revision. A synced note stays
inline on the server until its next user edit uploads the blobs and pushes the references. This
keeps a device with a fast clock from replacing a newer edit with a storage rewrite.

### Garbage collection

On startup, at most once a day, collect references from all rows, pending downloads, and
open editor documents. This includes trash, recovery drafts, and local copies. The sweep records
when it first sees each orphan and clears the timestamp if a later sweep finds a reference. A
local blob can be deleted after sweeps see it unreferenced at least seven days apart. R2 retains
its blobs until a future server sweep.

## Delivery

Stacked pull requests; the release waits for the last one.

1. Blob store, `BinaryRef`, image provider, and every reader accepting references.
2. Writers produce references, lock and unlock inline/extract, backup v4, exporters resolve.
3. Worker protocol 4 and client blob sync.
4. Migration, compaction, garbage collection.

Deploying the protocol 4 Worker needs Amit's OK. Every device must update to the new app
version at the same time.
