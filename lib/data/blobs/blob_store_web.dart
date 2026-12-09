import 'package:idb_shim/idb_client.dart';

import 'blob_store.dart';
import 'blob_store_indexed_db.dart';

Future<BlobStore> openBlobStore() => IndexedDbBlobStore.open(idbFactoryWeb);
