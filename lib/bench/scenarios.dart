import 'package:appflowy_editor/appflowy_editor.dart' as editor;
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../data/store.dart';
import '../ui/editor/note_editor_screen.dart';
import '../ui/folders_screen.dart';
import '../ui/notes_screen.dart';
import '../ui/search_screen.dart';
import '../ui/settings_screen.dart';
import '../ui/widgets/glass.dart';
import '../ui/widgets/inset_group.dart';
import '../ui/widgets/note_row.dart';
import 'driver.dart';
import 'fixture.dart';
import 'metrics.dart';

bool foldersReady(Widget widget) =>
    widget is ListRow && widget.title == 'All Notes' && widget.value == benchNoteCount.toString();

class BenchScenarios {
  BenchScenarios(this.driver, this.metrics, this.store);

  final BenchDriver driver;
  final BenchMetrics metrics;
  final NotesStore store;

  Future<void> run() async {
    await metrics.measure('folders_list_push_pop', () async {
      for (var i = 0; i < 5; i++) {
        await _openList();
        await _backTo((widget) => widget is FoldersScreen);
      }
    });

    await _openList();
    final list = await _scrollable((widget) => widget is NotesScreen);
    await metrics.measure('note_list_fling', () => _fling(list));
    list.jumpTo(0);
    await driver.pause(380);
    await metrics.measure('note_list_more', () => _menu('More', _button('More'), 'Select Notes'));
    await metrics.measure('note_context_menu', () async {
      await driver.tap('long note', _longNote, hold: const Duration(milliseconds: 580));
      await _dismissOverlay('Unpin Note');
    });

    await metrics.measure('open_long_note', () async {
      await driver.tap('long note', _longNote);
      await driver.widget(
        'note editor',
        (widget) => widget is NoteEditorScreen && widget.noteId == benchLongNoteId,
      );
      await driver.widget('document editor', (widget) => widget is editor.AppFlowyEditor);
      await driver.pause(380);
    });

    final original = (await store.note(benchLongNoteId))!.document;
    await metrics.measure('type_long_note', _typeLongNote);
    await driver.tap('Done', _button('Done'));
    await driver.pause(380);
    await metrics.measure('editor_more', () => _menu('More', _button('More'), 'Find in Note'));
    await metrics.measure('editor_share', () => _menu('Share', _button('Share'), 'Markdown'));

    await _backTo((widget) => widget is NotesScreen);
    await store.updateDocument(benchLongNoteId, original);
    await driver.tap(
      'Search',
      (widget) => widget is Semantics && widget.properties.label == 'Search',
    );
    await driver.widget('search page', (widget) => widget is SearchScreen);
    await driver.pause(380);
    await metrics.measure('search_typing', _typeSearch);
    await driver.tap('Cancel', _text('Cancel'));
    await driver.pause(380);

    await driver.tap('More', _button('More'));
    await driver.tap('Settings', _text('Settings'));
    await driver.widget('settings page', (widget) => widget is SettingsScreen);
    await driver.pause(380);
    await metrics.measure('settings_popup', () => _menu('Theme', _row('Theme'), 'Dark'));
    await metrics.measure('glass_dialog', () async {
      await driver.tap('Server', _row('Server'));
      await driver.widget('Sync Server dialog', _text('Sync Server'));
      await driver.pause(380);
      await driver.tap('Cancel', _text('Cancel'));
      await driver.until('dialog to close', () => driver.find(_text('Sync Server')) == null);
      await driver.pause(180);
    });
    final settings = await _scrollable((widget) => widget is SettingsScreen);
    await metrics.measure('settings_scroll', () => _fling(settings));
  }

  Future<void> _openList() async {
    await driver.tap('All Notes', foldersReady);
    await driver.widget('notes list', (widget) => widget is NotesScreen);
    await driver.widget('first note', _longNote, hittable: true);
    await driver.pause(380);
  }

  Future<void> _backTo(WidgetMatch page) async {
    await driver.tap('Back', _button('Back'));
    await driver.widget('previous page', page);
    await driver.pause(380);
  }

  Future<ScrollPosition> _scrollable(WidgetMatch page) async {
    final owner = await driver.widget('scrolling screen', page);
    final element = await driver.widget(
      'vertical scrolling page',
      (widget) => widget is Scrollable && widget.axisDirection == AxisDirection.down,
      below: owner,
    );
    return ((element as StatefulElement).state as ScrollableState).position;
  }

  Future<void> _fling(ScrollPosition position) async {
    final before = position.pixels;
    await driver.flingUp(position);
    await driver.pause(850);
    if (position.pixels < before + 80) {
      throw StateError(
        'Fling did not move the page: $before to ${position.pixels} (max ${position.maxScrollExtent})',
      );
    }
  }

  Future<void> _menu(String label, WidgetMatch trigger, String item) async {
    await driver.tap(label, trigger);
    await _dismissOverlay(item);
  }

  Future<void> _dismissOverlay(String item) async {
    final marker = _text(item);
    await driver.widget(item, marker);
    await driver.pause(380);
    await driver.tapAt(Offset(7, driver.viewport.height * 0.76));
    await driver.until('$item to close', () => driver.find(marker) == null);
    await driver.pause(180);
  }

  Future<void> _typeLongNote() async {
    final element = await driver.widget(
      'document editor',
      (widget) => widget is editor.AppFlowyEditor,
    );
    final state = (element.widget as editor.AppFlowyEditor).editorState;
    const path = [2];
    const text = 'Trail notes and survey results. ';
    final input = (text * 7).substring(0, 200);
    state.selection = editor.Selection.collapsed(editor.Position(path: path, offset: 0));
    for (var offset = 0; offset < input.length; offset++) {
      final node = state.getNodeAtPath(path)!;
      final transaction = state.transaction
        ..insertText(node, offset, input[offset])
        ..afterSelection = editor.Selection.collapsed(
          editor.Position(path: path, offset: offset + 1),
        );
      await state.apply(transaction);
      await driver.binding.endOfFrame;
    }
    if (!(state.getNodeAtPath(path)?.delta?.toPlainText().startsWith(input) ?? false)) {
      throw StateError('Editor did not insert all 200 characters');
    }
    // Include the app's debounced save and the dependent store updates.
    await driver.pause(550);
    final saved = await store.note(benchLongNoteId);
    if (!(saved?.plainText.contains(input) ?? false)) {
      throw StateError('Editor did not save the benchmark text');
    }
  }

  Future<void> _typeSearch() async {
    final field =
        (await driver.widget('search input', (widget) => widget is CupertinoSearchTextField)).widget
            as CupertinoSearchTextField;
    const query = 'granite ridge';
    for (var length = 1; length <= query.length; length++) {
      final text = query.substring(0, length);
      field.controller!.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: length),
      );
      field.onChanged!(text);
      await driver.binding.endOfFrame;
      await driver.pause(45);
    }
    await driver.widget('search result', _longNote);
  }
}

bool _longNote(Widget widget) => widget is NoteRow && widget.note.id == benchLongNoteId;

WidgetMatch _row(String title) =>
    (widget) => widget is ListRow && widget.title == title;

WidgetMatch _text(String value) =>
    (widget) =>
        widget is Text && widget.data == value ||
        widget is lg.GlassMenuItem && widget.title == value;

WidgetMatch _button(String label) =>
    (widget) =>
        widget is GlassIconButton && widget.label == label ||
        widget is BarIcon && widget.label == label;
