import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/notes_file.dart';
import 'package:raynotes/data/storage_health.dart';
import 'package:sembast/sembast.dart';

final _notes = stringMapStoreFactory.store('notes');

void main() {
  late Directory directory;
  late String path;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('raynotes-file-test-');
    path = '${directory.path}/raynotes.db';
  });
  tearDown(() => directory.delete(recursive: true));

  Future<(Database, StorageHealth)> open() async {
    final health = StorageHealth();
    final database = await openNotesFile(
      path,
      health,
      retryAfter: const Duration(milliseconds: 20),
    );
    addTearDown(database.close);
    return (database, health);
  }

  Future<Map<String, Object?>> titles(Database database) async => {
    for (final row in await _notes.find(database)) row.key: row.value['title'],
  };

  /// Writes three notes and returns the file's lines, the header first.
  Future<List<String>> writeNotes() async {
    final (database, health) = await open();
    for (final id in ['a', 'b', 'c']) {
      await _notes.record(id).put(database, {'title': 'Note $id'});
    }
    await database.close();
    expect(health.damaged, isFalse);
    return File(path).readAsLines();
  }

  List<File> copies() => [
    for (final file in directory.listSync())
      if (file is File && file.path.contains('.damaged-')) file,
  ];

  /// Makes compactions fail until the returned function runs.
  Future<Future<void> Function()> blockCompaction() async {
    final blocker = Directory('${directory.path}/~raynotes.db');
    await File('${blocker.path}/file').create(recursive: true);
    return () async => blocker.delete(recursive: true);
  }

  group('a damaged file', () {
    final damages = <String, (List<int> Function(List<String> lines), List<String> left)>{
      'with an unreadable header keeps every note': (
        (lines) => utf8.encode(['\u0000\u0000', ...lines.skip(1), ''].join('\n')),
        ['a', 'b', 'c'],
      ),
      'with a row under a damaged name keeps the others': (
        (lines) => utf8.encode(
          [lines[0], lines[1].replaceFirst('key', 'kez'), ...lines.skip(2), ''].join('\n'),
        ),
        ['b', 'c'],
      ),
      'with a row that lost its value keeps the others': (
        (lines) => utf8.encode(
          [lines[0], lines[1].replaceFirst('value', 'valud'), ...lines.skip(2), ''].join('\n'),
        ),
        ['b', 'c'],
      ),
      'without its header keeps every note': (
        (lines) => utf8.encode([...lines.skip(1), ''].join('\n')),
        ['a', 'b', 'c'],
      ),
      'with an unreadable row keeps the others': (
        (lines) => utf8.encode([lines[0], lines[1], '{"key":"b",\u0000', lines[3], ''].join('\n')),
        ['a', 'c'],
      ),
      'with a row that is not UTF-8 keeps the others': (
        (lines) => [
          ...utf8.encode('${lines[0]}\n${lines[1]}\n'),
          0xff,
          0xfe,
          ...utf8.encode('\n{"key":"b"\n${lines[3]}\n'),
        ],
        ['a', 'c'],
      ),
    };
    for (final MapEntry(key: name, value: (damage, left)) in damages.entries) {
      test(name, () async {
        final bytes = damage(await writeNotes());
        await File(path).writeAsBytes(bytes);

        final (database, health) = await open();
        expect(health.damaged, isTrue);
        expect((await titles(database)).keys, left);
        expect(await copies().single.readAsBytes(), bytes);
        await _notes.record('d').put(database, {'title': 'Note d'});
        await database.close();

        final (reopened, unseen) = await open();
        expect(unseen.damaged, isTrue, reason: 'nobody saw the notice yet');
        expect((await titles(reopened)).keys, [...left, 'd']);
        await unseen.markSeen();
        await reopened.close();
        final (_, healthy) = await open();
        expect(healthy.damaged, isFalse);
        expect(copies(), hasLength(1));
      });
    }

    test('without a readable line is set aside', () async {
      await File(path).writeAsBytes(List.filled(5000, 0));
      final (database, health) = await open();
      expect(health.damaged, isTrue);
      expect(await titles(database), isEmpty);
      expect(await copies().single.length(), 5000);
    });

    test('that is empty reports the loss', () async {
      await File(path).create();
      final (database, health) = await open();
      expect(health.damaged, isTrue);
      expect(await titles(database), isEmpty);
    });

    test('that has no room for a second file opens, and is copied later', () async {
      final lines = await writeNotes();
      final bytes = utf8.encode(['damaged', ...lines.skip(1), 'torn'].join('\n'));
      await File(path).writeAsBytes(bytes);
      final unblock = await blockCompaction();
      final (database, health) = await open();
      expect(health.damaged, isTrue);
      expect(health.compacted, isFalse);
      expect((await titles(database)).keys, ['a', 'b', 'c']);
      await _notes.record('d').put(database, {'title': 'Note d'});
      expect(copies(), isEmpty);

      await unblock();
      await database.compact();
      expect(health.compacted, isTrue);
      expect(await copies().single.readAsString(), startsWith('damaged\n'));
      await database.close();
      final (reopened, _) = await open();
      expect((await titles(reopened)).keys, ['a', 'b', 'c', 'd']);
    });
  });

  test('a last row without its line break keeps the next one', () async {
    final lines = await writeNotes();
    await File(path).writeAsString(lines.join('\n'));
    final (database, _) = await open();
    await _notes.record('d').put(database, {'title': 'Note d'});
    await database.close();
    final (reopened, health) = await open();
    expect(health.damaged, isFalse);
    expect((await titles(reopened)).keys, ['a', 'b', 'c', 'd']);
  });

  test('a new file and a save that was cut off are not damage', () async {
    final lines = await writeNotes();
    final text = '${lines.join('\n')}\n';
    await File(path).writeAsString(text.substring(0, text.length - 9));
    final (database, health) = await open();
    expect(health.damaged, isFalse);
    expect((await titles(database)).keys, ['a', 'b']);
    expect(copies(), isEmpty);
  });

  group('when the disk refuses writes', () {
    /// A directory at the file's path makes every write fail.
    Future<void> block() async {
      await File(path).rename('$path.real');
      await Directory(path).create();
    }

    Future<void> unblock() async {
      await Directory(path).delete();
      await File('$path.real').rename(path);
    }

    Future<void> written(StorageHealth health) async {
      while (health.writesFailing.value) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    test('changes are reported and written later', () async {
      await writeNotes();
      final (database, health) = await open();
      final reports = <bool>[];
      health.writesFailing.addListener(() => reports.add(health.writesFailing.value));
      await block();
      await _notes.record('a').put(database, {'title': 'First edit'});
      await _notes.record('a').put(database, {'title': 'Last edit'});
      await _notes.record('b').delete(database);
      expect(health.writesFailing.value, isTrue);
      expect(await titles(database), {'a': 'Last edit', 'c': 'Note c'});

      await unblock();
      await written(health);
      expect(reports, [true, false]);
      expect(await File(path).readAsString(), isNot(contains('First edit')));

      await _notes.record('d').put(database, {'title': 'Note d'});
      await database.close();
      final (reopened, healthy) = await open();
      expect(healthy.damaged, isFalse);
      expect(await titles(reopened), {'a': 'Last edit', 'c': 'Note c', 'd': 'Note d'});
    });

    test('a compaction that fails keeps the notes file', () async {
      await writeNotes();
      final (database, health) = await open();
      final unblock = await blockCompaction();
      for (var i = 0; i < 200; i++) {
        await _notes.record('a').put(database, {'title': 'Edit $i'});
      }
      await database.compact();
      expect(health.compacted, isFalse);
      expect(health.writesFailing.value, isFalse);
      await database.close();
      await unblock();

      final (reopened, healthy) = await open();
      expect(healthy.damaged, isFalse);
      expect(await titles(reopened), {'a': 'Edit 199', 'b': 'Note b', 'c': 'Note c'});
    });
  });
}
