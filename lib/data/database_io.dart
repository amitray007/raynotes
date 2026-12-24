import 'package:path_provider/path_provider.dart';
import 'package:sembast/sembast.dart';

import 'notes_file.dart';
import 'storage_health.dart';

Future<Database> openNotesDatabase([StorageHealth? health]) async {
  final dir = await getApplicationSupportDirectory();
  return openNotesFile('${dir.path}/raynotes.db', health ?? StorageHealth());
}
