import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'backup.dart';
import 'preferences.dart';
import 'store.dart';

const localBackupLimit = 5;
final _byStore = Expando<LocalBackups>();
final _backupName = RegExp(r'^(\d+)\.raynotes$');

LocalBackups localBackups(NotesStore store) => _byStore[store] ??= LocalBackups(store);

Future<Directory> _backupDirectory() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/backups');
}

class LocalBackup {
  const LocalBackup._(this._file, this.createdAt);

  final File _file;
  final DateTime createdAt;
}

/// App-private snapshots in the same format as manual .raynotes exports.
class LocalBackups {
  LocalBackups(this._store, {this._directory = _backupDirectory});

  final NotesStore _store;
  final Future<Directory> Function() _directory;
  final _revision = ValueNotifier(0);
  ValueListenable<int> get revision => _revision;

  Future<LocalBackup?>? _pending;
  bool _started = false;

  Future<List<LocalBackup>> list() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];
    final backups = <LocalBackup>[];
    await for (final file in directory.list(followLinks: false)) {
      if (file is! File) continue;
      final match = _backupName.firstMatch(file.uri.pathSegments.last);
      final stamp = int.tryParse(match?.group(1) ?? '');
      if (stamp == null) continue;
      backups.add(LocalBackup._(file, DateTime.fromMillisecondsSinceEpoch(stamp)));
    }
    return backups..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<LocalBackup> backupNow(DateTime now) async {
    final saved = await (_pending ?? _start(now));
    return saved ?? backupNow(now);
  }

  Future<LocalBackup?> backupIfDue(BackupSchedule schedule, DateTime now) {
    final interval = schedule.interval;
    if (interval == null) return Future.value();
    return _pending ?? _start(now, interval: interval);
  }

  Future<LocalBackup?> _start(DateTime now, {Duration? interval}) {
    final write = _write(now, interval: interval);
    return _pending = write.whenComplete(() => _pending = null);
  }

  Future<LocalBackup?> _write(DateTime now, {Duration? interval}) async {
    final old = await list();
    final latest = old.firstOrNull?.createdAt;
    if (interval != null && latest != null && now.isBefore(latest.add(interval))) return null;

    final stamp = now.millisecondsSinceEpoch;
    final previousStamp = latest?.millisecondsSinceEpoch ?? -1;
    final uniqueStamp = stamp > previousStamp ? stamp : previousStamp + 1;
    final directory = await (await _directory()).create(recursive: true);
    final staging = File('${directory.path}/.staging');
    final path = '${directory.path}/$uniqueStamp.$backupExtension';
    final text = await createBackup(_store, now: now);
    try {
      await staging.writeAsString(text, flush: true);
      final file = await staging.rename(path);
      final saved = LocalBackup._(file, DateTime.fromMillisecondsSinceEpoch(uniqueStamp));
      for (final expired in old.skip(localBackupLimit - 1)) {
        try {
          await expired._file.delete();
        } on FileSystemException catch (error) {
          debugPrint('Couldn’t remove an expired backup: ${error.message}');
        }
      }
      _revision.value++;
      return saved;
    } on Object {
      try {
        if (await staging.exists()) await staging.delete();
      } on FileSystemException {
        // A later backup can replace an incomplete staging file.
      }
      rethrow;
    }
  }

  Future<String> read(LocalBackup backup) => backup._file.readAsString();

  Future<int> restore(LocalBackup backup) async => restoreBackup(_store, await read(backup));

  /// Checks on resume and periodically during use. An enabled schedule does
  /// not need a separate process to open the live database.
  void startAutomatic() {
    if (_started) return;
    _started = true;

    Timer? timer;
    var schedule = BackupSchedule.off;
    Future<void> check() async {
      final state = WidgetsBinding.instance.lifecycleState;
      if (schedule == BackupSchedule.off || (state != null && state != AppLifecycleState.resumed)) {
        return;
      }
      try {
        await backupIfDue(schedule, DateTime.now());
      } catch (error) {
        debugPrint('Automatic backup failed: ${error.runtimeType}');
      }
    }

    void checkWhenIdle() {
      unawaited(SchedulerBinding.instance.scheduleTask(check, Priority.idle));
    }

    AppLifecycleListener(onResume: checkWhenIdle);
    _store.watchBackupSchedule().distinct().listen((value) {
      schedule = value;
      timer?.cancel();
      if (value != BackupSchedule.off) {
        checkWhenIdle();
        timer = Timer.periodic(const Duration(minutes: 15), (_) => checkWhenIdle());
      }
    });
  }
}
