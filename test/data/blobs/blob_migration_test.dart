import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/blobs/binary_resolver.dart';
import 'package:raynotes/data/blobs/blob_migration.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/blob_store_io.dart';
import 'package:raynotes/data/blobs/document_binaries.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

import '../../support/test_blobs.dart';

void main() {
  late Database db;
  late NotesStore store;
  late BlobStore blobs;

  setUp(() async {
    db = await newDatabaseFactoryMemory().openDatabase('notes.db');
    addTearDown(db.close);
    blobs = await openTestBlobs();
    store = await NotesStore.open(db, now: () => 1000);
  });

  test('moves every media field without changing revisions or adding pending writes', () async {
    final document = _document('aGVsbG8=');
    final live = await store.createNote(document: document, id: 'live');
    final trashed = await store.createNote(document: document, id: 'trash');
    await store.trashNote(trashed.id);
    final local = await store.createNote(document: document, id: 'local-conflict');
    final draft = (await store.saveRecoveredDraft(live, document))!;
    final locked = (await store.saveLocked((await store.createNote(document: document)).id, {
      'mac': 'sealed',
      'ciphertext': 'data:AQID',
    }, 'Locked'))!;
    final recoveries = stringMapStoreFactory.store('lockRecoveries');
    await recoveries.record('old-clear-draft').put(db, draft.toJson());

    final before = [live, (await store.note(trashed.id))!, local, draft];
    for (final pending in await store.pendingChanges()) {
      await store.markSynced(pending.key, pending.updatedAt);
    }

    final migration = BlobMigration(store, blobs);
    expect(await migration.run(), isTrue);
    expect(await store.readMeta(blobMigrationKey), 'done');

    final rewritten = (await store.note(live.id))!.document;
    final root = rewritten['document'] as Map;
    final data = root['data'] as Map;
    final photo = data[pagePhotoAttribute] as Map;
    final image = (root['children'] as List)[1] as Map;
    final attachment = (root['children'] as List)[2] as Map;
    final attachmentData = attachment['data'] as Map;
    final expectedFields = {
      (image['data'] as Map)['url'] as String: 'hello'.codeUnits,
      attachmentData['bytes'] as String: [1, 2, 3],
      data[pageCoverAttribute] as String: [4],
      photo['source'] as String: [5],
      photo['blurred'] as String: [6],
    };
    expect(expectedFields, hasLength(5));
    for (final MapEntry(key: ref, value: bytes) in expectedFields.entries) {
      expect(ref, startsWith('rnblob:'));
      expect(await blobs.get(ref), bytes);
    }
    expect(attachmentData, containsPair('name', 'scan.pdf'));
    expect(attachmentData, containsPair('size', 3));
    expect(photo, containsPair('blur', 0.6));

    for (final old in before) {
      final note = (await store.note(old.id))!;
      expect(note.toJson(), {...old.toJson(), 'document': rewritten});
    }
    expect((await recoveries.record('old-clear-draft').get(db))!['document'], rewritten);
    expect((await store.note(locked.id))!.toJson(), locked.toJson());
    expect(await store.pendingChanges(), isEmpty);
    expect(await blobs.list(), unorderedEquals(expectedFields.keys));

    expect(await migration.run(), isTrue);
    expect((await store.note(live.id))!.updatedAt, live.updatedAt);
  }, skip: !blobWritesEnabled);

  test('resumes deferred notes after reopening the store and skips finished rows', () async {
    final deferred = await store.createNote(document: _document('AQID'), id: 'a');
    final ready = await store.createNote(document: _document('BAUG'), id: 'b');
    final release = store.holdNoteForEditing(deferred.id);

    expect(await BlobMigration(store, blobs).run(), isFalse);
    expect((await store.note(deferred.id))!.document, deferred.document);
    expect((await store.note(ready.id))!.updatedAt, ready.updatedAt);
    expect(await store.readMeta(blobMigrationKey), isNull);

    release();
    final reopened = await NotesStore.open(db);
    expect(await BlobMigration(reopened, blobs).run(), isTrue);
    expect(noteBlobIds((await reopened.note(deferred.id))!.document), isNotEmpty);
    expect((await reopened.note(ready.id))!.updatedAt, ready.updatedAt);
  }, skip: !blobWritesEnabled);

  test('a concurrent edit wins the compare-and-set and is migrated on retry', () async {
    final note = await store.createNote(document: _document('AQID'));
    final edited = _document('aGVsbG8=');
    final intercepted = _InterceptPut(blobs, (_) async {
      await store.updateDocument(note.id, edited, expected: note);
    });

    expect(await BlobMigration(store, intercepted).run(), isFalse);
    final winner = (await store.note(note.id))!;
    expect(winner.document, edited);
    expect(await BlobMigration(store, blobs).run(), isTrue);
    final rewritten = (await store.note(note.id))!;
    final image = notePhotos(rewritten.document['document']).single;
    expect(await blobs.get(image), 'hello'.codeUnits);
    expect(rewritten.editedAt, winner.editedAt);
    expect(rewritten.updatedAt, winner.updatedAt);
    expect((await store.pendingChanges()).single.updatedAt, winner.updatedAt);
  }, skip: !blobWritesEnabled);

  test('restarts after a committed batch and keeps its deferred editor', () async {
    final editing = await store.createNote(document: _document('AQID'), id: 'a');
    final first = await store.createNote(document: _document('aGVsbG8='), id: 'b');
    for (var i = 0; i < 30; i++) {
      final id = 'text-${i.toString().padLeft(2, '0')}';
      await store.createNote(document: noteDocumentFromLines(['Text']), id: id);
    }
    final nextBatch = await store.createNote(document: _document('BAUG'), id: 'z');
    final release = store.holdNoteForEditing(editing.id);
    final holdTextNote = store.holdNoteForEditing('text-00');
    addTearDown(holdTextNote);
    final interrupted = _InterceptPut(blobs, (bytes) async {
      if (bytes.length == 3 && bytes.first == 4) throw StateError('write failed');
    }, once: false);

    await expectLater(BlobMigration(store, interrupted).run(), throwsStateError);
    expect(await store.readMeta('$blobMigrationKey.notes'), {
      'after': 'text-29',
      'deferred': ['a'],
    });
    expect(noteBlobIds((await store.note(first.id))!.document), isNotEmpty);
    expect((await store.note(nextBatch.id))!.document, nextBatch.document);
    expect((await store.note(editing.id))!.document, editing.document);

    release();
    final reopened = await NotesStore.open(db);
    expect(await BlobMigration(reopened, blobs).run(), isFalse);
    expect(await BlobMigration(reopened, blobs).run(), isTrue);
    expect(noteBlobIds((await reopened.note(editing.id))!.document), isNotEmpty);
    expect(noteBlobIds((await reopened.note(nextBatch.id))!.document), isNotEmpty);
  }, skip: !blobWritesEnabled);

  test('writes large legacy media as the same bytes in the file store', () async {
    final directory = await Directory.systemTemp.createTemp('raynotes-migrate-large-');
    addTearDown(() => directory.delete(recursive: true));
    final localBlobs = await FileBlobStore.open(directory);
    final bytes = Uint8List(2 * 1024 * 1024);
    final note = await store.createNote(document: _document(base64Encode(bytes)));
    final expected = 'rnblob:5647f05ec18958947d32874eeb788fa396a05d0bab7c1b71f112ceb7e9b31eee';

    expect(await BlobMigration(store, localBlobs).run(), isTrue);
    final migrated = (await store.note(note.id))!;
    expect(notePhotos(migrated.document['document']).single, expected);
    expect(await localBlobs.get(expected), bytes);
  }, skip: !blobWritesEnabled);

  test('a failed blob put leaves the entire row inline and retries it', () async {
    final note = await store.createNote(document: _document('aGVsbG8='));
    final interrupted = _InterceptPut(blobs, (_) async => throw StateError('write failed'));

    await expectLater(BlobMigration(store, interrupted).run(), throwsStateError);
    expect((await store.note(note.id))!.toJson(), note.toJson());
    expect(await store.readMeta(blobMigrationKey), isNull);

    expect(await BlobMigration(store, blobs).run(), isTrue);
    expect(noteBlobIds((await store.note(note.id))!.document), hasLength(5));
  }, skip: !blobWritesEnabled);
}

Map<String, Object?> _document(String image) {
  final document = noteDocumentFromLines(['Media note']);
  final page = document['document'] as Map;
  page['data'] = {
    pageCoverAttribute: 'BA==',
    pagePhotoAttribute: {'source': 'BQ==', 'blurred': 'data:;base64,Bg==', 'blur': 0.6},
  };
  page['children'] = [
    ...page['children'] as List,
    {
      'type': 'image',
      'data': {'url': image},
    },
    {
      'type': attachmentBlockType,
      'data': {'bytes': 'data:application/pdf;base64,AQID', 'name': 'scan.pdf', 'size': 3},
    },
  ];
  return document;
}

class _InterceptPut implements BlobStore {
  _InterceptPut(this._blobs, this._afterPut, {this.once = true});

  final BlobStore _blobs;
  final Future<void> Function(Uint8List) _afterPut;
  final bool once;
  bool _called = false;

  @override
  Future<String> put(Uint8List bytes) async {
    final ref = await _blobs.put(bytes);
    if (!once || !_called) {
      _called = true;
      await _afterPut(bytes);
    }
    return ref;
  }

  @override
  Future<Uint8List?> get(String ref) => _blobs.get(ref);

  @override
  Future<bool> has(String ref) => _blobs.has(ref);

  @override
  Future<void> delete(String ref) => _blobs.delete(ref);

  @override
  Future<void> deleteIfOlderThan(String ref, DateTime cutoff) =>
      _blobs.deleteIfOlderThan(ref, cutoff);

  @override
  Future<List<String>> list() => _blobs.list();
}
