import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raynotes/app.dart';
import 'package:raynotes/data/note_content.dart';
import 'package:raynotes/data/note_lock.dart';
import 'package:raynotes/data/preferences.dart';
import 'package:raynotes/data/store.dart';
import 'package:raynotes/sync/sync_engine.dart';
import 'package:raynotes/ui/editor/links.dart';
import 'package:raynotes/ui/folder_editor.dart';
import 'package:raynotes/ui/note_actions.dart';
import 'package:raynotes/ui/widgets/dialogs.dart';
import 'package:raynotes/ui/widgets/glass.dart';
import 'package:raynotes/ui/widgets/note_row.dart';
import 'package:sembast/sembast_memory.dart' show newDatabaseFactoryMemory;

Future<void> _launch(WidgetTester tester, {required bool solid}) async {
  final (db, store) = (await tester.runAsync(() async {
    final db = await newDatabaseFactoryMemory().openDatabase('popovers.db');
    final store = await NotesStore.open(db);
    await store.setReduceTransparency(solid);
    await store.createNote(document: noteDocumentFromLines(['Trip Photos', 'Pack bags']));
    return (db, store);
  }))!;
  final locker = NoteLocker(iterations: 1);
  final sync = SyncEngine(store);
  addTearDown(() async {
    sync.dispose();
    locker.dispose();
    await db.close();
  });
  await tester.pumpWidget(RaynotesApp(store: store, sync: sync, locker: locker));
  await tester.pumpAndSettle();
}

Set<String> _underlined(WidgetTester tester) {
  final found = <String>{};
  void visit(RenderObject object) {
    if (object is RenderParagraph) {
      object.text.visitChildren((span) {
        if (span.style?.decoration?.contains(TextDecoration.underline) ?? false) {
          found.add(object.text.toPlainText());
        }
        return true;
      });
    }
    if (object is RenderEditable &&
        (object.text?.style?.decoration?.contains(TextDecoration.underline) ?? false)) {
      found.add('field: ${object.text!.toPlainText()}');
    }
    object.visitChildren(visit);
  }

  tester.binding.renderViews.forEach(visit);
  return found;
}

/// Collects underlined text on every frame while a surface opens or closes.
Future<Set<String>> _sweep(WidgetTester tester) async {
  final found = <String>{};
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    found.addAll(_underlined(tester));
  }
  return found;
}

Finder _button(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is GlassIconButton && widget.label == label ||
      widget is Semantics && widget.properties.label == label,
);

typedef _Open = FutureOr<Object?> Function(BuildContext context);

final _popovers = <String, _Open>{
  'notice': (context) => showNotice(context, title: 'Saved', message: 'Your notes are safe.'),
  'destructive confirmation': (context) => confirmDestructive(
    context,
    title: 'Delete?',
    message: 'This cannot be undone.',
    actionLabel: 'Delete',
  ),
  'fields dialog': (context) => showFieldsDialog(
    context,
    title: 'Sync Server',
    message: 'Enter the address.',
    fields: const [
      DialogField(placeholder: 'Address'),
      DialogField(placeholder: 'Token', secure: true),
    ],
    isValid: (_) => true,
  ),
  'action menu': (context) => showActionMenu<int>(
    context,
    title: 'Share As',
    actions: const [MenuAction(0, 'Markdown'), MenuAction(1, 'Delete', destructive: true)],
  ),
  'toast': (context) => showToast(context, 'Copied as Markdown'),
  'new folder sheet': openFolderEditor,
  'link sheet': (context) => showLinkSheet(context),
  'system dialog': (context) => showCupertinoDialog<void>(
    context: context,
    builder: (_) => const Center(child: Text('Recording')),
  ),
};

void main() {
  for (final solid in [false, true]) {
    for (final MapEntry(key: name, value: open) in _popovers.entries) {
      testWidgets('$name text has no underline (solid: $solid)', (tester) async {
        await _launch(tester, solid: solid);
        final before = tester.allRenderObjects.whereType<RenderParagraph>().length;
        unawaited(Future.value(open(tester.element(find.text('Folders').first))));
        final underlined = await _sweep(tester);

        final after = tester.allRenderObjects.whereType<RenderParagraph>().length;
        expect(after, greaterThan(before), reason: '$name did not open');
        expect(underlined, isEmpty);
        await tester.pump(const Duration(seconds: 3));
      });
    }

    testWidgets('menus and panels have no underlined text (solid: $solid)', (tester) async {
      await _launch(tester, solid: solid);
      final found = <String, Set<String>>{};
      Future<void> tap(String step, Finder finder) async {
        if (finder.evaluate().isEmpty) {
          found['$step MISSING'] = {'-'};
          return;
        }
        await tester.tap(finder.hitTestable().last, warnIfMissed: false);
        final lines = await _sweep(tester);
        if (lines.isNotEmpty) found[step] = lines;
      }

      Future<void> dismiss() async {
        await tester.tapAt(const Offset(7, 450));
        await _sweep(tester);
      }

      await tester.binding.setSurfaceSize(const Size(411, 914));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      await tap('open notes', find.text('Notes'));
      await tap('list more', _button('More'));
      await tap('sort by', find.text('Sort By'));
      await dismiss();
      await dismiss();
      final press = await tester.startGesture(tester.getCenter(find.byType(NoteRow).first));
      final lifting = await _sweep(tester);
      if (lifting.isNotEmpty) found['note menu'] = lifting;
      await press.up();
      await dismiss();
      await tap('open note', find.byType(NoteRow).first);
      await tap('editor more', _button('More'));
      await dismiss();
      await tap('editor share', _button('Share'));
      await dismiss();
      debugPrint('SWEEP solid=$solid $found');
      expect(found, isEmpty);
    });
  }
}
