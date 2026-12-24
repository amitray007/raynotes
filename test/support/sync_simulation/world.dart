import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:raynotes/data/blobs/binary_ref.dart';
import 'package:raynotes/data/blobs/blob_store.dart';
import 'package:raynotes/data/blobs/document_binaries.dart';
import 'package:raynotes/data/models.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';

import 'device.dart';
import 'step.dart';

/// A promise of the sync design that a run broke.
class RuleBroken implements Exception {
  const RuleBroken(this.rule, this.detail);

  final String rule;
  final String detail;

  @override
  String toString() => '$rule: $detail';
}

/// One state of a note that some device held, and the state it was made from.
class _Version {
  _Version(this.note, this.device, this.parent, {required this.byUser});

  final Note note;

  /// Whether a user made it. The app makes the others: expiry, folder repairs, password changes.
  final bool byUser;
  final String device;
  final _Version? parent;

  bool descendsFrom(_Version other) {
    for (var at = parent; at != null; at = at.parent) {
      if (identical(at, other)) return true;
    }
    return false;
  }

  @override
  String toString() =>
      '${note.updatedAt}/$device'
      '${note.purged
          ? ' deleted'
          : note.locked
          ? ' locked'
          : ''} "${note.plainText.replaceAll('\n', ' ')}"';
}

/// Three devices, one Worker, and a record of everything the user did.
class World {
  World(this._server, this._name, this._directory) : _endpoint = '$_server/$_name';

  static const _start = 1800000000000;
  static const _clockError = Duration(hours: 1);

  final String _server;
  final String _name;
  final Directory _directory;
  String _endpoint;
  int _servers = 1;
  int _now = _start;
  int _edits = 0;

  final _devices = <String, SimulatedDevice>{};
  final _notes = <String>[];
  final _folders = <String>[];
  final _passwords = <String>[];
  final _photoIds = <String, String>{};
  final _clocksAhead = <String>{};

  /// Devices that locked a note or set a password.
  final _lockUsers = <String>{};
  final _versions = <String, List<_Version>>{};
  final _held = <String, Map<String, _Version>>{};

  Iterable<SimulatedDevice> get devices => _devices.values;

  Future<void> open() async {
    for (final name in ['A', 'B', 'C']) {
      await _addDevice(name);
    }
  }

  Future<SimulatedDevice> _addDevice(String name) async {
    final files = await Directory('${_directory.path}/$name').create(recursive: true);
    final device = _devices[name] = SimulatedDevice(
      name,
      now: () => _now + (_clocksAhead.contains(name) ? _clockError.inMilliseconds : 0),
      directory: files,
    );
    device.network
      ..serverNow = (() => _now)
      ..runMeanwhile = ((step) async {
        await _perform(step);
        await _record(step);
      });
    await device.open(_endpoint);
    return device;
  }

  Future<void> close() async {
    for (final device in devices) {
      await device.close();
    }
    for (var server = 1; server <= _servers; server++) {
      await SimulatedNetwork.control(Uri.parse(_endpointAt(server)), 'close');
    }
  }

  String _endpointAt(int server) => server == 1 ? '$_server/$_name' : '$_server/$_name-$server';

  Future<void> run(List<Step> steps) async {
    for (final step in steps) {
      _now += 1000;
      final device = _devices[step.device]!;
      if (device.killed) await device.reopen(_endpoint);
      final fault = step.fault;
      if (fault?.kind == FaultKind.killAtCommit) {
        device.network.reset();
        device.killAtCommit(fault!.at);
      } else {
        device.network.reset(fault);
      }
      try {
        await _perform(step);
      } on AppKilled {
        // The next step on this device starts the app again.
      }
      device.cancelKill();
      await _record(step);
    }
  }

  // What a user does

  Future<void> _perform(Step step) async {
    final device = _devices[step.device]!;
    if (device.killed) return;
    final store = device.store;
    final note = step.first < _notes.length ? await store.note(_notes[step.first]) : null;
    final visible = note != null && note.visible ? note : null;
    String? folderAt(int index) => index < _folders.length ? _folders[index] : null;
    switch (step.kind) {
      case StepKind.create:
        final id = 'note-${_notes.length}';
        _notes.add(id);
        await store.createNote(id: id, document: noteDocumentFromLines([id, _newText()]));
      case StepKind.edit:
        if (visible == null) return;
        final text = _newText();
        await _editDocument(device, visible, (children) => children.add(_paragraph(text)));
      case StepKind.pin:
        if (visible != null) await store.setPinned(visible.id, !visible.pinned);
      case StepKind.trash:
        if (visible != null) await store.trashNote(visible.id);
      case StepKind.restore:
        if (note != null) await store.restoreNote(note.id);
      case StepKind.purge:
        if (note != null && !note.purged) await store.purgeNote(note.id);
      case StepKind.move:
        final folder = folderAt(step.second);
        if (visible != null && folder != null) await store.moveNote(visible.id, folder);
      case StepKind.attach:
        if (visible == null) return;
        final photo = await device.blobs.put(_photo(step.second));
        _photoIds[BinaryRef.idOf(photo)!] = 'photo ${step.second}';
        await _editDocument(device, visible, (children) => children.add(_image(photo)));
      case StepKind.detach:
        if (visible == null) return;
        await _editDocument(
          device,
          visible,
          (children) => children.removeWhere((child) => (child as Map)['type'] == 'image'),
        );
      case StepKind.createFolder:
        final folder = await store.createFolder('folder ${_folders.length}');
        _folders.add(folder.id);
      case StepKind.nestFolder:
        final (child, parent) = (folderAt(step.first), folderAt(step.second));
        if (child != null && parent != null) await store.moveFolder(child, parent);
      case StepKind.trashFolder:
        if (folderAt(step.first) case final id?) await store.removeFolder(id);
      case StepKind.restoreFolder:
        if (folderAt(step.first) case final id?) await store.restoreFolder(id);
      case StepKind.purgeFolder:
        if (folderAt(step.first) case final id?) await store.purgeFolder(id);
      case StepKind.setPassword:
        if ((await store.notePasswordState()).check != null) return;
        _lockUsers.add(device.name);
        await device.locker.configurePassword(store, _newPassword());
      case StepKind.lock:
        if (visible == null || visible.locked) return;
        _lockUsers.add(device.name);
        if (await _unlockSession(device) != null) await device.locker.lockNote(store, visible);
      case StepKind.unlock:
        if (visible == null || !visible.locked) return;
        final clear = await _openLocked(device, visible);
        if (clear != null) await store.removeLock(visible.id, clear.document, expected: visible);
      case StepKind.changePassword:
        _lockUsers.add(device.name);
        final current = await _unlockSession(device);
        if (current != null) {
          await device.locker.changePassword(store, current, _newPassword());
        }
      case StepKind.sync:
        await device.syncNow();
      case StepKind.collectGarbage:
        await device.collectGarbage();
      case StepKind.switchServer:
        _endpoint = _endpointAt(++_servers);
        await _useServer(device);
      case StepKind.clockAhead:
        _clocksAhead.add(device.name);
      case StepKind.waitDays:
        _now += Duration(days: step.first).inMilliseconds;
    }
  }

  String _newText() => 'edit${_edits++}.';

  String _newPassword() {
    final password = 'password ${_passwords.length}';
    _passwords.add(password);
    return password;
  }

  Uint8List _photo(int index) => Uint8List.fromList(utf8.encode('photo $index'));

  Map<String, Object?> _paragraph(String text) => {
    'type': 'paragraph',
    'data': {
      'delta': [
        {'insert': text},
      ],
    },
  };

  Map<String, Object?> _image(String url) => {
    'type': 'image',
    'data': {'url': url},
  };

  Future<void> _useServer(SimulatedDevice device) async {
    await device.sync.saveSettings(SyncSettings(endpoint: _endpoint, token: simulatedToken));
    await device.downloadsFinished();
  }

  Future<void> _editDocument(
    SimulatedDevice device,
    Note note,
    void Function(List<Object?> children) change,
  ) async {
    Map<String, Object?> changed(Map<String, Object?> document) {
      final copy = jsonDecode(jsonEncode(document)) as Map<String, Object?>;
      change((copy['document'] as Map)['children'] as List<Object?>);
      return copy;
    }

    if (!note.locked) {
      await device.store.updateDocument(note.id, changed(note.document), expected: note);
      return;
    }
    final clear = await _openLocked(device, note);
    if (clear == null) return;
    await device.locker.saveEditedNote(device.store, note, changed(clear.document), clear.key);
  }

  /// Enters the device's current Notes password, which the user remembers.
  Future<String?> _unlockSession(SimulatedDevice device) async {
    for (final password in _passwords.reversed) {
      if (await device.locker.validatePassword(device.store, password: password)) return password;
    }
    return null;
  }

  Future<({Map<String, Object?> document, NoteKey key})?> _openLocked(
    SimulatedDevice device,
    Note note,
  ) async {
    if (await _unlockSession(device) == null) return null;
    final key = await device.locker.keyFor(note.lock!);
    final document = key == null ? null : await device.locker.open(note.lock!, key);
    return document == null ? null : (document: document, key: key!);
  }

  // What each device held

  /// Reads every device after [step]. Without a step, only the app itself can have changed a note.
  Future<void> _record([Step? step]) async {
    final byUser = step != null && !step.kind.usesNetwork && step.kind != StepKind.changePassword;
    for (final device in devices) {
      if (device.killed) continue;
      final held = _held.putIfAbsent(device.name, () => {});
      for (final id in _notes) {
        final note = await device.store.note(id);
        if (note == null) {
          held.remove(id);
          continue;
        }
        final before = held[id];
        if (before != null && _sameContent(before.note, note)) continue;
        final versions = _versions.putIfAbsent(id, () => []);
        final known = versions.where((version) => _sameContent(version.note, note)).firstOrNull;
        if (known == null) versions.add(_Version(note, device.name, before, byUser: byUser));
        held[id] = known ?? versions.last;
      }
    }
  }

  bool _sameContent(Note a, Note b) =>
      a.updatedAt == b.updatedAt &&
      a.purged == b.purged &&
      a.lock?['mac'] == b.lock?['mac'] &&
      jsonEncode(a.document) == jsonEncode(b.document);

  // The rules

  static const _maxRounds = 8;

  /// Lets every device sync in peace, then checks that nothing was lost.
  Future<void> settleAndCheck() async {
    for (final device in devices) {
      _now += 1000;
      await device.network.deliverLate(Uri.parse(_endpoint));
      await device.reopen(_endpoint);
      await _useServer(device);
    }
    await _syncUntilQuiet();
    final observer = await _addDevice('new device');
    await observer.syncNow();
    await _record();
    await _checkDeletions();
    await _checkContentKept();
    await _checkSameNotes();
    await _checkPasswords();
    await _checkNewestWon();
    await _checkPhotos();
    await _checkQuiet();
  }

  Future<void> _syncUntilQuiet() async {
    for (var round = 0; round < _maxRounds; round++) {
      var busy = false;
      for (final device in devices) {
        _now += 1000;
        device.network.reset();
        await device.syncNow();
        busy |= device.network.pushes > 0 || (await device.store.pendingChanges()).isNotEmpty;
      }
      await _record();
      if (!busy) break;
    }
    for (final device in devices) {
      final status = device.sync.status.value;
      final pending = await device.store.pendingChanges();
      if (status.phase != SyncPhase.idle || pending.isNotEmpty) {
        throw RuleBroken(
          'sync-finishes',
          '${device.name} is ${status.phase.name} (${status.error}) with '
              '${pending.map((record) => record.key).join(', ')} still queued',
        );
      }
    }
  }

  Future<void> _checkSameNotes() async {
    final expected = await _contents(_devices['A']!);
    for (final device in devices.skip(1)) {
      final actual = await _contents(device);
      for (final key in {...expected.keys, ...actual.keys}) {
        if (expected[key] != actual[key]) {
          throw RuleBroken(
            'same-notes-everywhere',
            '$key is ${expected[key]} on A and ${actual[key]} on ${device.name}',
          );
        }
      }
    }
  }

  Future<Map<String, String>> _contents(SimulatedDevice device) async => {
    for (final id in _notes)
      if (await device.store.note(id) case final note?)
        id: note.purged ? 'deleted' : jsonEncode(note.toJson()),
    for (final note in await device.store.allNotes())
      if (!_notes.contains(note.id) && !isLocalSyncCopy(note.id))
        note.id: jsonEncode(note.toJson()),
    for (final folder in await device.store.allFolders())
      'folder ${folder.id}': folder.removed ? 'removed' : jsonEncode(folder.toJson()),
  };

  /// What a device keeps for itself: rejected edits, as local copies and recoveries.
  Future<int> _keptAside(SimulatedDevice device) async =>
      (await device.store.allNotes()).where((note) => isLocalSyncCopy(note.id)).length +
      (await device.store.lockRecoveries()).length;

  Future<Set<Object?>> _recoveredMacs() async => {
    for (final device in devices)
      for (final recovery in await device.store.lockRecoveries()) recovery.note.lock!['mac'],
  };

  /// The newest version of a note wins, unless a note lock rejected it: a lock refuses a clear edit
  /// or a delete by a device that has not seen it, and a losing password leaves a recovery. A lock
  /// never refuses a change that was made from the version it protects, unless another device used
  /// locks at the same time and its password won.
  Future<void> _checkNewestWon() async {
    final recovered = await _recoveredMacs();
    for (final MapEntry(key: id, value: versions) in _versions.entries) {
      final newest = _newest(versions);
      final current = _held['A']![id];
      if (current != null && current.note.updatedAt >= newest.note.updatedAt) continue;
      if (newest.note.purged && (current?.note.purged ?? false)) continue;
      final rejected = newest.note.locked
          ? recovered.contains(newest.note.lock!['mac'])
          : versions.any((v) => v.note.locked && !newest.descendsFrom(v)) ||
                (current?.note.locked ?? false);
      final contested = newest.note.locked && _lockUsers.any((name) => name != newest.device);
      final undone = current != null && newest.descendsFrom(current) && !contested;
      if (!rejected || undone) {
        throw RuleBroken('newest-version-wins', '$id went from $newest to ${current ?? 'nothing'}');
      }
    }
  }

  _Version _newest(Iterable<_Version> versions) =>
      versions.reduce((a, b) => b.note.updatedAt > a.note.updatedAt ? b : a);

  /// Only a user, or the 30-day cleanup of Recently Deleted, deletes a note, and it stays deleted
  /// until a user changes it later on a device that has not seen the delete.
  Future<void> _checkDeletions() async {
    final recovered = await _recoveredMacs();
    for (final MapEntry(key: id, value: versions) in _versions.entries) {
      final current = _held['A']![id];
      if (current == null) continue;
      final deleted = versions.where((v) => v.note.purged && v.byUser).firstOrNull;
      if (current.note.purged) {
        if (deleted == null) _checkExpiry(id, current, versions, recovered);
        continue;
      }
      if (deleted == null) continue;
      final unseenLock = current.note.locked && !deleted.descendsFrom(current);
      final changedLater = versions.any(
        (v) =>
            v.byUser &&
            !v.note.purged &&
            v.note.updatedAt >= deleted.note.updatedAt &&
            (identical(v, current) || current.descendsFrom(v)),
      );
      if (!unseenLock && !changedLater) {
        throw RuleBroken('deleted-note-stays-deleted', '$id came back as $current');
      }
    }
  }

  /// The cleanup must not delete a note that a user has edited since it went to Recently Deleted,
  /// unless the edit is in a recovery because a password change lost.
  void _checkExpiry(String id, _Version current, List<_Version> versions, Set<Object?> recovered) {
    final trashed = versions.where((v) => v.note.inTrash).toList();
    if (trashed.isEmpty) throw RuleBroken('deleted-only-on-request', '$id became $current');
    final expired = _newest(trashed).note.deletedAt!;
    final edits = versions.where((v) => v.note.visible && v.note.editedAt > expired);
    if (edits.isEmpty) return;
    final edit = _newest(edits);
    if (recovered.contains(edit.note.lock?['mac'])) return;
    throw RuleBroken('edited-note-survives-expiry', '$id lost $edit');
  }

  static final _content = RegExp(r'edit\d+\.|photo \d');

  /// Text and photos that a user added are in the note, in a copy, or in a recovery, unless a user
  /// made a version without them at the same time or later.
  Future<void> _checkContentKept() async {
    final kept = <String>{};
    Future<Iterable<String>> read(SimulatedDevice device, Note note) async =>
        _content.allMatches(await _text(device, note)).map((match) => match[0]!);
    for (final device in devices) {
      for (final note in await device.store.allNotes()) {
        kept.addAll(await read(device, note));
      }
      for (final recovery in await device.store.lockRecoveries()) {
        kept.addAll(await read(device, recovery.note));
      }
    }
    for (final MapEntry(key: id, value: versions) in _versions.entries) {
      // _checkDeletions has already judged a deleted note.
      if (_held['A']![id]?.note.purged ?? false) continue;
      final contents = [
        for (final version in versions) (await read(_devices['A']!, version.note)).toSet(),
      ];
      for (final item in contents.expand((content) => content).toSet().difference(kept)) {
        final holders = [
          for (final (i, version) in versions.indexed)
            if (contents[i].contains(item)) version,
        ];
        final last = _newest(holders).note.updatedAt;
        final replaced = versions.any(
          (v) => v.byUser && !holders.contains(v) && v.note.updatedAt >= last,
        );
        if (!replaced) throw RuleBroken('typed-content-kept', '$item of $id is gone');
      }
    }
  }

  /// Reads a note with any password the user ever had. Every locked note must open with one.
  Future<String> _text(SimulatedDevice device, Note note) async {
    final lock = note.lock;
    if (lock == null) return _documentText(note.document);
    for (final password in _passwords.reversed) {
      final locker = NoteLocker(iterations: 1)..setPassword(password);
      final key = await locker.keyFor(lock);
      final document = key == null ? null : await locker.open(lock, key);
      locker.dispose();
      if (document != null) return _documentText(document);
    }
    throw RuleBroken('locked-notes-readable', 'no password opens ${note.id} on ${device.name}');
  }

  /// The text of a document, with each photo written as the text that its file holds.
  String _documentText(Map<String, Object?> document) => [
    ...documentLines(document),
    for (final block in ((document['document'] as Map?)?['children'] as List?) ?? const [])
      if ((block as Map)['type'] == 'image') _photoText((block['data'] as Map)['url'] as String),
  ].join('\n');

  String _photoText(String source) => switch (BinaryRef.parse(source)) {
    BinaryRef(:final id?) => _photoIds[id] ?? 'an unknown photo',
    BinaryRef(:final inlineBytes?) => utf8.decode(inlineBytes),
    _ => 'an unreadable photo',
  };

  /// Every device accepts the same password, and it opens every locked note.
  Future<void> _checkPasswords() async {
    final revision = passwordRevision(await _devices['A']!.store.notePasswordState());
    for (final device in devices) {
      final state = await device.store.notePasswordState();
      if (state.check == null) continue;
      if (passwordRevision(state) != revision) {
        throw RuleBroken('one-password', '${device.name} uses another password than A');
      }
      if (await _unlockSession(device) == null) {
        throw RuleBroken('one-password', 'the user cannot unlock ${device.name}');
      }
      for (final note in await device.store.lockedNotes()) {
        if (await _openLocked(device, note) == null) {
          throw RuleBroken(
            'locked-notes-readable',
            'the current password does not open ${note.id} on ${device.name}',
          );
        }
      }
    }
  }

  Future<void> _checkPhotos() async {
    for (final device in devices) {
      for (final note in await device.store.allNotes()) {
        for (final id in noteBlobIds(note.document)) {
          final bytes = await device.blobs.get('${BinaryRef.prefix}$id');
          if (bytes == null || await blobIdFor(bytes) != id) {
            throw RuleBroken('photos-kept', '${note.id} on ${device.name} lost its photo');
          }
        }
      }
    }
  }

  Future<String> _state(SimulatedDevice device) async =>
      '${await _keptAside(device)} ${await _contents(device)}';

  /// Once everything has synced, another sync sends nothing and changes nothing.
  Future<void> _checkQuiet() async {
    final before = {for (final device in devices) device.name: await _state(device)};
    _now += 1000;
    for (final device in devices) {
      device.network.reset();
      await device.syncNow();
      if (device.network.pushes > 0 || before[device.name] != await _state(device)) {
        throw RuleBroken('repeated-sync-changes-nothing', '${device.name} changed again');
      }
    }
  }
}
