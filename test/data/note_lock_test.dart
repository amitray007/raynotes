import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/store.dart';
import 'package:sembast/sembast_memory.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Few rounds keep the test fast; the app uses many more.
  NoteLocker locker() => NoteLocker(iterations: 1000);

  test('a sealed note opens with the password and hides its text', () async {
    final a = locker()..setPassword('correct horse');
    final document = noteDocumentFromLines(['Bank', 'PIN 4321']);
    final envelope = await a.seal(document, await a.newKey());
    expect(envelope.toString(), isNot(contains('4321')));

    final b = locker();
    expect(b.isUnlocked, isFalse);
    expect(await b.unlock(envelope, 'wrong'), isNull);
    expect(b.isUnlocked, isFalse);
    final key = await b.unlock(envelope, 'correct horse');
    expect(key, isNotNull);
    expect(await b.open(envelope, key!), document);
    expect(await b.keyFor(envelope), isNotNull);

    b.lockAll();
    expect(b.isUnlocked, isFalse);
    expect(await b.keyFor(envelope), isNull);
  });

  test('the store keeps only the title of a locked note in the clear', () async {
    final store = await NotesStore.open(await newDatabaseFactoryMemory().openDatabase('lock'));
    final note = await store.createNote(
      document: noteDocumentFromLines(['Bank', 'PIN 4321 #money']),
    );
    final a = locker()..setPassword('pw');
    final envelope = await a.seal(note.document, await a.newKey());

    final locked = (await store.saveLocked(note.id, envelope, 'Bank'))!;
    expect(locked.locked, isTrue);
    expect(locked.title, 'Bank');
    expect(locked.plainText, isNot(contains('4321')));
    expect(locked.tags, isEmpty);
    expect(await store.search('4321'), isEmpty);
    expect((await store.anyLockedNote())?.id, note.id);

    final open = (await store.removeLock(note.id, note.document))!;
    expect(open.locked, isFalse);
    expect(open.tags, ['money']);
    expect(await store.anyLockedNote(), isNull);
  });
}
