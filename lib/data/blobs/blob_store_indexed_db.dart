import 'dart:typed_data';

import 'package:idb_shim/idb.dart';

import 'binary_ref.dart';
import 'blob_store.dart';

class IndexedDbBlobStore implements BlobStore {
  IndexedDbBlobStore._(this._database);

  static const _databaseName = 'raynotes-blobs';
  static const _storeName = 'blobs';
  static const _ageStore = 'blobAges';

  final Database _database;

  static Future<IndexedDbBlobStore> open(IdbFactory factory) async {
    final database = await factory.open(
      _databaseName,
      version: 2,
      onUpgradeNeeded: (event) {
        if (event.oldVersion == 0) event.database.createObjectStore(_storeName);
        event.database.createObjectStore(_ageStore);
      },
    );
    return IndexedDbBlobStore._(database);
  }

  void close() => _database.close();

  @override
  Future<String> put(Uint8List bytes) async {
    checkBlobSize(bytes.length);
    final content = Uint8List.fromList(bytes);
    final id = await blobIdFor(content);
    final transaction = _writeTransaction();
    final store = transaction.objectStore(_storeName);
    if (await store.getKey(id) == null) await store.put(content, id);
    // Give a new note time to publish its reference when it reuses old bytes.
    await transaction.objectStore(_ageStore).put(DateTime.now().millisecondsSinceEpoch, id);
    await transaction.completed;
    return '${BinaryRef.prefix}$id';
  }

  @override
  Future<Uint8List?> get(String ref) async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return null;
    final transaction = _database.transaction(_storeName, idbModeReadOnly);
    final bytes = await transaction.objectStore(_storeName).getObject(id);
    await transaction.completed;
    return bytes as Uint8List?;
  }

  @override
  Future<bool> has(String ref) async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return false;
    final transaction = _database.transaction(_storeName, idbModeReadOnly);
    final key = await transaction.objectStore(_storeName).getKey(id);
    await transaction.completed;
    return key != null;
  }

  @override
  Future<void> delete(String ref) async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return;
    final transaction = _writeTransaction();
    await transaction.objectStore(_storeName).delete(id);
    await transaction.objectStore(_ageStore).delete(id);
    await transaction.completed;
  }

  @override
  Future<void> deleteIfOlderThan(String ref, DateTime cutoff) async {
    final id = BinaryRef.idOf(ref);
    if (id == null) return;
    final transaction = _writeTransaction();
    final blobs = transaction.objectStore(_storeName);
    final ages = transaction.objectStore(_ageStore);
    if (await blobs.getKey(id) != null) {
      final writtenAt = await ages.getObject(id) as int?;
      if (writtenAt == null) {
        // V1 entries have no known age. Start their grace period now.
        await ages.put(DateTime.now().millisecondsSinceEpoch, id);
      } else if (writtenAt < cutoff.millisecondsSinceEpoch) {
        await blobs.delete(id);
        await ages.delete(id);
      }
    }
    await transaction.completed;
  }

  Transaction _writeTransaction() =>
      _database.transactionList([_storeName, _ageStore], idbModeReadWrite);

  @override
  Future<List<String>> list() async {
    final transaction = _database.transaction(_storeName, idbModeReadOnly);
    final keys = await transaction.objectStore(_storeName).getAllKeys();
    await transaction.completed;
    return [for (final id in keys) '${BinaryRef.prefix}$id'];
  }
}
