import 'package:sembast_web/sembast_web.dart';

import 'storage_health.dart';

/// IndexedDB reports its own failures, so [health] stays untouched.
Future<Database> openNotesDatabase([StorageHealth? health]) =>
    databaseFactoryWeb.openDatabase('raynotes');
