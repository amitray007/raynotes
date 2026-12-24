import {
  acceptPasswordCheck, BadRequest, isCommitted, isEnvelope, isObject, parsePush, PASSWORD_CHECK_KEY,
  passwordSalt, previousRevisions, publicRecord, RotationConflict, visibleRecord,
  type IndexEntry, type RecordStore, type StoredRecord, type SyncRecord,
} from './sync';

const NOTE_KEY = /^note\/[A-Za-z0-9_-]{1,64}$/;
const ATTEMPT = /^[a-f0-9]{32}$/;

export async function rotate(store: RecordStore, body: unknown, now: () => number): Promise<void> {
  if (!isObject(body) || typeof body.attempt !== 'string' || !ATTEMPT.test(body.attempt)) {
    throw new BadRequest('Expected a password rotation attempt');
  }
  const { attempt } = body;
  const [next] = parsePush({ records: [body.check] });
  if (next?.key !== PASSWORD_CHECK_KEY) throw new BadRequest('Expected a password check');
  const currentRaw = await store.get(PASSWORD_CHECK_KEY);
  const current = visibleRecord(currentRaw, null);
  if (current && passwordSalt(current) === passwordSalt(next)) return;
  if (current && !acceptPasswordCheck(next, current)) throw new RotationConflict();

  if (Array.isArray(body.records)) {
    for (const record of parsePush({ records: body.records })) {
      await stageNote(store, record, attempt, current, passwordSalt(next));
    }
    return;
  }
  if (!Array.isArray(body.keys) ||
      !body.keys.every((key) => typeof key === 'string' && NOTE_KEY.test(key))) {
    throw new BadRequest('Expected the keys of all notes in the rotation');
  }
  await commit(store, next, new Set<string>(body.keys), attempt, currentRaw, now);
}

async function stageNote(
  store: RecordStore,
  submitted: SyncRecord,
  attempt: string,
  check: StoredRecord | null,
  revision: string,
): Promise<void> {
  const lock = submitted.data.lock;
  if (!NOTE_KEY.test(submitted.key) || !isEnvelope(lock) ||
      lock.passwordRevision !== revision || submitted.data.purged === true) {
    throw new BadRequest('Expected a note sealed with the new password');
  }
  const raw = await store.get(submitted.key);
  const existing = visibleRecord(raw, check);
  const prior = existing?.data.lock;
  // A base names the envelope that the device resealed. If another device has
  // unlocked the note since, the resealed text is out of date.
  if (existing && (existing.updatedAt >= submitted.updatedAt ||
      (isObject(prior) ? prior.mac !== lock.rotationBase || prior.salt === lock.salt
        : lock.rotationBase != null))) {
    throw new RotationConflict();
  }
  const record = publicRecord(submitted);
  const staged = { attempt, record };
  if (JSON.stringify(raw?.staged) === JSON.stringify(staged)) return;
  const base = existing ? publicRecord(existing) : { key: record.key, updatedAt: 0, data: {} };
  await store.put({ ...base, rev: existing?.rev ?? 0, staged }, raw);
}

async function commit(
  store: RecordStore,
  next: SyncRecord,
  expected: Set<string>,
  attempt: string,
  currentRaw: StoredRecord | null,
  now: () => number,
): Promise<void> {
  const current = visibleRecord(currentRaw, null);
  const revisions = new Set(previousRevisions(next));
  if (current) revisions.add(passwordSalt(current));
  let lastRev = now() * 1000;
  for (const entry of await store.index()) {
    lastRev = Math.max(lastRev, entry.rev);
    if (entry.stagedAttempt === attempt) {
      if (!expected.delete(entry.key)) throw new RotationConflict();
    } else if (await isManagedLock(store, entry, current, revisions)) {
      throw new RotationConflict();
    }
  }
  if (expected.size !== 0) throw new RotationConflict();
  // Staged rows stay hidden until this conditional write publishes both the
  // new check and the revision at which every staged note becomes visible.
  const rev = await store.reserveRevisions?.(lastRev + 1, 1) ?? lastRev + 1;
  await store.put({ ...next, rev, committedRotation: attempt }, currentRaw);
}

async function isManagedLock(
  store: RecordStore,
  entry: IndexEntry,
  current: StoredRecord | null,
  revisions: Set<string>,
): Promise<boolean> {
  if (!NOTE_KEY.test(entry.key)) return false;
  if (isCommitted(entry.stagedAttempt, current)) return true;
  if (entry.lockRevision !== undefined) {
    return entry.lockRevision === '' || revisions.has(entry.lockRevision);
  }
  const note = visibleRecord(await store.get(entry.key), current);
  const lock = note?.data.lock;
  return note?.data.purged !== true && isObject(lock) &&
    (lock.passwordRevision == null || revisions.has(String(lock.passwordRevision)));
}
