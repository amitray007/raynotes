import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:idb_shim/idb_client.dart';
import 'package:web/web.dart';

import 'blob_store.dart';
import 'blob_store_indexed_db.dart';

Future<BlobStore> openBlobStore() => IndexedDbBlobStore.open(idbFactoryWeb);

Future<T> withOriginBlobLock<T>(Future<T> Function() job) async {
  final navigator = window.navigator;
  if (!navigator.has('locks')) return job();
  late T result;
  JSPromise<JSAny?> run(Lock _) => job().then<JSAny?>((value) {
    result = value;
    return null;
  }).toJS;
  await navigator.locks.request('raynotes-blob-jobs', run.toJS).toDart;
  return result;
}
