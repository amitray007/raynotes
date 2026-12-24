import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'backup.dart';
import 'preferences.dart';
import 'store.dart';

const localBackupLimit = 5;
final _byStore = Expando<LocalBackups>();
const _folderKey = 'localBackup.folder';
const _folderChannel = MethodChannel('raynotes/backup-folder');
final _backupName = RegExp(r'^(\d+)(?:-omitted-(\d+))?(?:-missing-(\d+))?\.raynotes$');

LocalBackups localBackups(NotesStore store) => _byStore[store] ??= LocalBackups(store);

Future<Directory> _backupDirectory() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/backups');
}

class LocalBackup {
  const LocalBackup._(
    this._location,
    this.createdAt, {
    this.shared = false,
    this.omittedDrafts = 0,
    this.missingMedia = 0,
  });

  final String _location;
  final bool shared;
  final DateTime createdAt;
  final int omittedDrafts;

  /// Photos and files that were lost when this backup was made.
  final int missingMedia;
}

/// App-private snapshots in the same format as manual .raynotes exports.
class LocalBackups {
  LocalBackups(this._store, {this._directory = _backupDirectory}) {
    _store.addCloseCallback(_dispose);
  }

  final NotesStore _store;
  final Future<Directory> Function() _directory;
  final _revision = ValueNotifier(0);
  ValueListenable<int> get revision => _revision;

  Future<LocalBackup?>? _pending;
  String? _activeTree;
  AppLifecycleListener? _lifecycle;
  StreamSubscription<BackupSchedule>? _scheduleSubscription;
  Timer? _timer;
  bool _disposed = false;
  String? automaticError;

  Future<Map?> get _destination => _store.readMeta<Map>(_folderKey);

  Future<String> destinationLabel() async =>
      (await _destination)?['name'] as String? ?? 'App Folder';

  /// Android deletes the app folder when the app is uninstalled.
  Future<bool> usesAppFolder() async => await _destination == null;

  Future<void> chooseFolder() async {
    final picked = await _folderChannel.invokeMapMethod<String, String>('pick');
    if (picked == null || _disposed) return;
    await _store.writeMeta(_folderKey, picked);
    _notifyRevision();
  }

  Future<void> useAppFolder() async {
    await _store.deleteMeta(_folderKey);
    _notifyRevision();
  }

  Future<List<LocalBackup>> list() async => _list((await _destination)?['uri'] as String?);

  Future<List<LocalBackup>> _list(String? tree) async {
    final files = <String, String>{};
    if (tree != null) {
      files.addAll((await _folderChannel.invokeMapMethod<String, String>('list', tree))!);
    } else {
      final directory = await _directory();
      if (!await directory.exists()) return [];
      await for (final file in directory.list(followLinks: false)) {
        if (file is File) files[file.uri.pathSegments.last] = file.path;
      }
    }
    final backups = <LocalBackup>[];
    for (final entry in files.entries) {
      final match = _backupName.firstMatch(entry.key);
      final stamp = int.tryParse(match?.group(1) ?? '');
      if (stamp == null || stamp > 8640000000000000) continue;
      backups.add(
        LocalBackup._(
          entry.value,
          DateTime.fromMillisecondsSinceEpoch(stamp),
          shared: tree != null,
          omittedDrafts: int.tryParse(match?.group(2) ?? '') ?? 0,
          missingMedia: int.tryParse(match?.group(3) ?? '') ?? 0,
        ),
      );
    }
    return backups..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<LocalBackup> backupNow(DateTime now) async {
    final tree = (await _destination)?['uri'] as String?;
    return await _enqueue(tree, now) ?? (throw StateError('Local backups are closed.'));
  }

  Future<LocalBackup?> backupIfDue(BackupSchedule schedule, DateTime now) async {
    final interval = schedule.interval;
    if (interval == null || _disposed) return null;
    return _enqueue((await _destination)?['uri'] as String?, now, interval: interval);
  }

  Future<LocalBackup?> _enqueue(String? tree, DateTime now, {Duration? interval}) async {
    while (!_disposed && _pending != null) {
      if (_activeTree == tree) {
        final saved = await _pending;
        if (saved != null || interval != null) return saved;
      } else {
        // A different destination owns the staging file until its write completes.
        try {
          await _pending;
        } on Exception {
          // An inaccessible old folder must not block a write to the new one.
        }
      }
    }
    if (_disposed) return null;
    _activeTree = tree;
    return _pending = _write(tree, now, interval: interval).whenComplete(() => _pending = null);
  }

  Future<LocalBackup?> _write(String? tree, DateTime now, {Duration? interval}) async {
    final old = await _list(tree);
    final latest = old.firstOrNull?.createdAt;
    if (interval != null && latest != null && now.isBefore(latest.add(interval))) return null;

    final stamp = now.millisecondsSinceEpoch;
    final previousStamp = latest?.millisecondsSinceEpoch ?? -1;
    final uniqueStamp = stamp > previousStamp ? stamp : previousStamp + 1;
    final directory = await (await _directory()).create(recursive: true);
    final staging = File('${directory.path}/.staging');
    var omittedDrafts = 0;
    var missingMedia = 0;
    try {
      final file = await staging.open(mode: FileMode.write);
      try {
        await for (final chunk in backupBytes(
          _store,
          now: now,
          onOmittedDrafts: (count) => omittedDrafts = count,
          onMissingMedia: (count) => missingMedia = count,
        )) {
          await file.writeFrom(chunk);
        }
        await file.flush();
      } finally {
        await file.close();
      }
      // Listing can recover each archive's warning without reading its note bodies.
      final name = [
        '$uniqueStamp',
        if (omittedDrafts > 0) 'omitted-$omittedDrafts',
        if (missingMedia > 0) 'missing-$missingMedia',
      ].join('-');
      final location = tree == null
          ? (await staging.rename('${directory.path}/$name.$backupExtension')).path
          : (await _folderChannel.invokeMethod<String>('write', {
              'tree': tree,
              'name': '$name.$backupExtension',
              'file': staging.path,
            }))!;
      final saved = LocalBackup._(
        location,
        DateTime.fromMillisecondsSinceEpoch(uniqueStamp),
        shared: tree != null,
        omittedDrafts: omittedDrafts,
        missingMedia: missingMedia,
      );
      for (final expired in _expired([saved, ...old])) {
        try {
          if (expired.shared) {
            await _folderChannel.invokeMethod<void>('delete', expired._location);
          } else {
            await File(expired._location).delete();
          }
        } on Exception catch (error) {
          debugPrint('Couldn’t remove an expired backup: $error');
        }
      }
      automaticError = null;
      _notifyRevision();
      return saved;
    } finally {
      try {
        if (await staging.exists()) await staging.delete();
      } on FileSystemException {
        // A later backup can replace an incomplete staging file.
      }
    }
  }

  /// The backups after the newest [localBackupLimit]. One that misses less
  /// media than all newer ones stays, because it can hold the only copy.
  Iterable<LocalBackup> _expired(List<LocalBackup> newestFirst) sync* {
    var leastMissing = newestFirst.first.missingMedia;
    var extra = 0;
    for (final (index, backup) in newestFirst.indexed) {
      final holdsMore = backup.missingMedia < leastMissing;
      if (holdsMore) leastMissing = backup.missingMedia;
      if (index < localBackupLimit) continue;
      if (holdsMore && extra < localBackupLimit) {
        extra++;
      } else {
        yield backup;
      }
    }
  }

  Stream<List<int>> openRead(LocalBackup backup) async* {
    if (!backup.shared) {
      yield* File(backup._location).openRead();
      return;
    }
    final path = (await _folderChannel.invokeMethod<String>('copy', backup._location))!;
    final file = File(path);
    try {
      yield* file.openRead();
    } finally {
      await file.delete();
    }
  }

  Future<String> read(LocalBackup backup) => utf8.decoder.bind(openRead(backup)).join();

  Future<int> restore(LocalBackup backup) async =>
      restoreBackupStream(_store, openRead(backup), temporaryDirectory: await _directory());

  void _notifyRevision() {
    if (!_disposed) _revision.value++;
  }

  void _setAutomaticError(String? message) {
    if (_disposed || automaticError == message) return;
    automaticError = message;
    _notifyRevision();
  }

  /// Checks on resume and periodically during use. An enabled schedule does
  /// not need a separate process to open the live database.
  void startAutomatic() {
    if (_disposed || _lifecycle != null) return;

    var schedule = BackupSchedule.off;
    Future<void> check() async {
      final state = WidgetsBinding.instance.lifecycleState;
      if (_disposed ||
          schedule == BackupSchedule.off ||
          (state != null && state != AppLifecycleState.resumed)) {
        return;
      }
      try {
        await backupIfDue(schedule, DateTime.now());
        _setAutomaticError(null);
      } on FormatException catch (error) {
        _setAutomaticError(error.message);
      } catch (error) {
        _setAutomaticError('Couldn’t save the automatic backup.');
        debugPrint('Automatic backup failed: ${error.runtimeType}');
      }
    }

    void checkWhenIdle() {
      if (!_disposed) unawaited(SchedulerBinding.instance.scheduleTask(check, Priority.idle));
    }

    _lifecycle = AppLifecycleListener(onResume: checkWhenIdle);
    _scheduleSubscription = _store.watchBackupSchedule().distinct().listen((value) {
      schedule = value;
      _timer?.cancel();
      if (value != BackupSchedule.off) {
        checkWhenIdle();
        _timer = Timer.periodic(const Duration(minutes: 15), (_) => checkWhenIdle());
      }
    });
  }

  Future<void> _dispose() async {
    _disposed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    _revision.dispose();
    await _scheduleSubscription?.cancel();
    try {
      // A write already in progress can finish before the store closes the DB.
      await _pending;
    } catch (_) {
      // The original caller receives the write failure.
    }
  }
}
