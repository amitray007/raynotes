import 'package:flutter/foundation.dart';
import 'package:sembast/sembast.dart';

/// What the notes file reports to the app: damage found when it was opened,
/// and changes that do not reach the disk now.
class StorageHealth {
  static final _byDatabase = Expando<StorageHealth>();

  /// Null for a database that is not a notes file.
  static StorageHealth? of(Database database) => _byDatabase[database];

  void attach(Database database) => _byDatabase[database] = this;

  /// Part of the file could not be read, so some notes may be missing. It
  /// stays true over restarts until [markSeen].
  bool damaged = false;

  /// Call it after the user saw the notice about the damage.
  Future<void> Function() markSeen = () async {};

  /// True while changes are only in memory, for example on a full disk.
  final writesFailing = ValueNotifier(false);

  /// Whether the last compaction replaced the file. It fails without space for
  /// a second file, and old versions of the rows are then still on the disk.
  bool compacted = true;
}
