import 'package:appflowy_editor/appflowy_editor.dart' as editor;
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../data/store.dart';
import '../ui/editor/note_editor_screen.dart';
import '../ui/folders_screen.dart';
import '../ui/notes_screen.dart';
import '../ui/search_screen.dart';
import '../ui/settings/page.dart';
import '../ui/widgets/glass.dart';
import '../ui/widgets/inset_group.dart';
import '../ui/widgets/note_row.dart';
import '../ui/widgets/notes_page.dart';
import 'driver.dart';
import 'fixture.dart';
import 'metrics.dart';

const stressRepeats = 20;

/// Which group of interactions RAYNOTES_BENCH_STRESS repeats.
const stressSet = int.fromEnvironment('RAYNOTES_BENCH_STRESS_SET', defaultValue: 1);
const _stress2Repeats = 10;
const soakLoops = int.fromEnvironment('RAYNOTES_BENCH_SOAK_LOOPS', defaultValue: 40);

bool foldersReady(Widget widget) =>
    widget is ListRow &&
    widget.title == 'Notes' &&
    widget.value == (benchNoteCount ~/ benchFolderCount).toString();

class BenchScenarios {
  BenchScenarios(this.driver, this.metrics, this.store);

  final BenchDriver driver;
  final BenchMetrics metrics;
  final NotesStore store;

  Future<void> run() async {
    await _revealRow('All Notes', (widget) => widget is FoldersScreen);
    await metrics.measure('folders_list_push_pop', () async {
      for (var i = 0; i < 5; i++) {
        await _openList();
        await _backTo((widget) => widget is FoldersScreen);
      }
    });

    await _openList();
    final list = await _scrollable(_notesPage);
    await metrics.measure('note_list_fling', () => _fling(list));
    await _restoreListTop();
    await driver.pause(380);
    await metrics.measure('note_list_more', () => _menu('More', _button('More'), 'Select Notes'));
    await _restoreListTop();
    await metrics.measure('note_context_menu', () async {
      await driver.tap(
        'long note for context menu',
        _longNote,
        hold: const Duration(milliseconds: 580),
      );
      await _dismissOverlay('Unpin Note');
    });

    await _restoreListTop();
    await metrics.measure('open_long_note', () async {
      await driver.tap('long note for editor', _longNote);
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

    await _backTo(_notesPage);
    await store.updateDocument(benchLongNoteId, original);
    await driver.tap(
      'Search',
      (widget) => widget is Semantics && widget.properties.label == 'Search',
    );
    await driver.widget('search page', (widget) => widget is SearchScreen);
    await driver.pause(380);
    await metrics.measure('search_typing', _typeSearch);
    await driver.tap('Close Search', _button('Close Search'));
    await driver.until(
      'search to close',
      () => driver.find((widget) => widget is SearchScreen) == null,
    );
    await driver.pause(380);

    await driver.tap('More', _button('More'));
    await driver.tap('Settings', _text('Settings'));
    bool settingsPage(Widget widget) => widget is NotesPage && widget.title == 'Settings';
    await driver.widget('settings page', settingsPage);
    await driver.pause(380);
    await _revealRow('Appearance', settingsPage);
    await metrics.measure('settings_popup', () async {
      await driver.tap('Appearance', _row('Appearance'));
      await driver.widget(
        'appearance page',
        (widget) => widget is SettingsPage && widget.title == 'Appearance',
      );
      await driver.widget('Dark theme preview', _text('Dark'), hittable: true);
      await driver.pause(380);
      await _backTo(settingsPage);
    });
    await _revealRow('Sync', settingsPage);
    await driver.tap('Sync', _row('Sync'));
    await driver.widget('sync page', (widget) => widget is SettingsPage && widget.title == 'Sync');
    await driver.pause(380);
    await metrics.measure('glass_dialog', () async {
      await driver.tap('Server', _row('Server'));
      await driver.widget('Sync Server dialog', _text('Sync Server'));
      await driver.pause(380);
      await driver.tap('Cancel', _text('Cancel'));
      await driver.until('dialog to close', () => driver.find(_text('Sync Server')) == null);
      await driver.pause(180);
    });
    await _backTo(settingsPage);
    final owner = await driver.widget('Settings after returning from Sync', settingsPage);
    await driver.until(
      'Settings return transition',
      () => ModalRoute.of(owner)?.secondaryAnimation?.isDismissed ?? true,
    );
    final settings = await _scrollable(settingsPage);
    settings.jumpTo(0);
    await driver.binding.endOfFrame;
    await driver.pause(380);
    await metrics.measure('settings_scroll', () => _fling(settings));
  }

  /// Repeats small interactions to expose costs that grow with use.
  Future<void> runStress() => switch (stressSet) {
    2 => _runStress2(),
    3 => _runStress3(),
    _ => _runStress1(),
  };

  Future<void> _runStress1() async {
    await _revealRow('All Notes', (widget) => widget is FoldersScreen);
    await _openList();
    for (var i = 0; i < stressRepeats; i++) {
      await _restoreListTop();
      await metrics.measure(
        'stress_list_more:$i',
        () => _menu('More', _button('More'), 'Select Notes'),
      );
    }
    for (var i = 0; i < stressRepeats; i++) {
      await _restoreListTop();
      await metrics.measure('stress_context_menu:$i', () async {
        await driver.tap('long note', _longNote, hold: const Duration(milliseconds: 580));
        await _dismissOverlay('Unpin Note');
      });
    }
    for (var i = 0; i < stressRepeats; i++) {
      await _openSearch();
      // Leave time for the keyboard to finish rising.
      await driver.pause(900);
      await metrics.measure('stress_search_close:$i', _closeSearch);
    }
  }

  Future<void> _runStress2() async {
    bool folders(Widget widget) => widget is FoldersScreen;
    await _revealRow('All Notes', folders);
    for (var i = 0; i < _stress2Repeats; i++) {
      await metrics.measure('stress_new_folder:$i', () async {
        await driver.tap('New Folder', _button('New Folder'));
        await driver.pause(900);
        await driver.tap('Close', _button('Close'));
        await driver.widget('Folders', folders);
        await driver.pause(600);
      });
    }
    await _openList();
    for (var i = 0; i < _stress2Repeats; i++) {
      await _restoreListTop();
      await metrics.measure('stress_row_swipe:$i', () async {
        final row = await driver.widget('long note', _longNote, hittable: true);
        final width = driver.viewport.width;
        await driver.swipe(row, -width * 0.45);
        await driver.pause(400);
        await driver.swipe(row, width * 0.45);
        await driver.pause(400);
      });
    }
    for (var i = 0; i < _stress2Repeats; i++) {
      await metrics.measure('stress_compose:$i', () async {
        await driver.tap('New Note', _button('New Note'));
        await driver.widget('note editor', (widget) => widget is NoteEditorScreen);
        await driver.pause(900);
        await _backTo(_notesPage);
      });
    }
    await _restoreListTop();
    await driver.tap('long note for editor', _longNote);
    await driver.widget('document editor', (widget) => widget is editor.AppFlowyEditor);
    await driver.pause(600);
    for (var i = 0; i < _stress2Repeats; i++) {
      await metrics.measure('stress_editor_keyboard:$i', () async {
        await _placeCaret();
        await driver.pause(900);
        await driver.tap('Done', _button('Done'));
        await driver.pause(700);
      });
    }
    for (var i = 0; i < _stress2Repeats; i++) {
      await _placeCaret();
      await driver.pause(900);
      await metrics.measure('stress_format_panel:$i', () async {
        await driver.tap('Format', _semantics('Format'));
        await driver.pause(600);
        await driver.tap('Done', _button('Done'));
        await driver.pause(700);
      });
    }
    for (var i = 0; i < _stress2Repeats; i++) {
      await metrics.measure(
        'stress_editor_more:$i',
        () => _menu('More', _button('More'), 'Find in Note'),
      );
    }
    final page = await _scrollable((widget) => widget is NoteEditorScreen);
    for (var i = 0; i < _stress2Repeats; i++) {
      page.jumpTo(page.minScrollExtent);
      await driver.binding.endOfFrame;
      await metrics.measure('stress_editor_fling:$i', () => _fling(page));
    }
  }

  Future<void> _runStress3() async {
    await _revealRow('All Notes', (widget) => widget is FoldersScreen);
    await _openList();
    for (var i = 0; i < _stress2Repeats; i++) {
      await _restoreListTop();
      final row = await driver.widget(
        'unpinned note',
        (widget) => widget is NoteRow && !widget.note.pinned,
        hittable: true,
      );
      final id = (row.widget as NoteRow).note.id;
      bool note(Widget widget) => widget is NoteRow && widget.note.id == id;
      await metrics.measure('stress_pin:$i', () => _noteMenuAction(note, 'Pin Note'));
      await _restoreListTop();
      await metrics.measure('stress_unpin:$i', () => _noteMenuAction(note, 'Unpin Note'));
    }
    for (var i = 0; i < _stress2Repeats; i++) {
      await _restoreListTop();
      await metrics.measure('stress_select_mode:$i', () async {
        await driver.tap('More', _button('More'));
        await driver.tap('Select Notes', _text('Select Notes'));
        await driver.pause(400);
        final picked = <String>{};
        for (var n = 0; n < 3; n++) {
          final row = await driver.widget(
            'note to select',
            (widget) => widget is NoteRow && !picked.contains(widget.note.id),
            hittable: true,
          );
          picked.add((row.widget as NoteRow).note.id);
          await driver.tap('note to select', (widget) => identical(widget, row.widget));
          await driver.pause(150);
        }
        await driver.tap('Done', _button('Done'));
        await driver.pause(500);
      });
    }
    for (var i = 0; i < _stress2Repeats; i++) {
      await _restoreListTop();
      final sort = i.isEven ? 'Title' : 'Date Edited';
      await metrics.measure('stress_sort:$i', () async {
        await driver.tap('More', _button('More'));
        await driver.tap('Sort By', _text('Sort By'));
        await driver.pause(400);
        await driver.tap(sort, _text(sort));
        await driver.pause(700);
      });
    }
    await _restoreListTop();
    await driver.tap('long note for editor', _longNote);
    await driver.widget('document editor', (widget) => widget is editor.AppFlowyEditor);
    await driver.pause(600);
    bool checklist(Widget widget) => widget.runtimeType.toString() == '_ChecklistCircle';
    for (var i = 0; i < _stress2Repeats; i++) {
      await metrics.measure('stress_checklist:$i', () async {
        await driver.tap('checklist item', checklist);
        await driver.pause(500);
      });
    }
  }

  Future<void> _noteMenuAction(WidgetMatch note, String action) async {
    await driver.tap('note', note, hold: const Duration(milliseconds: 580));
    await driver.widget(action, _text(action));
    await driver.pause(380);
    await driver.tap(action, _text(action));
    await driver.until('$action to close', () => driver.find(_text(action)) == null);
    await driver.pause(500);
  }

  Future<void> _placeCaret() async {
    final element = await driver.widget(
      'document editor',
      (widget) => widget is editor.AppFlowyEditor,
    );
    final state = (element.widget as editor.AppFlowyEditor).editorState;
    state.selection = editor.Selection.collapsed(editor.Position(path: const [2], offset: 0));
    await driver.binding.endOfFrame;
  }

  /// Loops a mixed session so costs that accumulate with use show as a trend.
  Future<void> runSoak() async {
    await _revealRow('All Notes', (widget) => widget is FoldersScreen);
    for (var i = 0; i < soakLoops; i++) {
      await metrics.measure('soak_open_list:$i', _openList);
      await metrics.measure(
        'soak_list_more:$i',
        () => _menu('More', _button('More'), 'Select Notes'),
      );
      await metrics.measure('soak_context_menu:$i', () async {
        await driver.tap('long note', _longNote, hold: const Duration(milliseconds: 580));
        await _dismissOverlay('Unpin Note');
      });
      await metrics.measure('soak_open_note:$i', () async {
        await driver.tap('long note for editor', _longNote);
        await driver.widget('document editor', (widget) => widget is editor.AppFlowyEditor);
        await driver.pause(380);
      });
      await metrics.measure('soak_close_note:$i', () => _backTo(_notesPage));
      await _openSearch();
      await driver.pause(900);
      await metrics.measure('soak_search_close:$i', _closeSearch);
      await metrics.measure(
        'soak_close_list:$i',
        () => _backTo((widget) => widget is FoldersScreen),
      );
    }
  }

  Future<void> _openSearch() async {
    await driver.tap(
      'Search',
      (widget) => widget is Semantics && widget.properties.label == 'Search',
    );
    await driver.widget('search page', (widget) => widget is SearchScreen);
  }

  Future<void> _closeSearch() async {
    await driver.tap('Close Search', _button('Close Search'));
    await driver.until(
      'search to close',
      () => driver.find((widget) => widget is SearchScreen) == null,
    );
    // Include the rest of the keyboard's exit.
    await driver.pause(500);
  }

  Future<void> _openList() async {
    await driver.tap('All Notes', _row('All Notes'));
    await driver.widget('notes list', _notesPage);
    await driver.widget('first note', _longNote, hittable: true);
    await driver.pause(380);
  }

  Future<void> _restoreListTop() async {
    final page = await driver.widget('notes list', _notesPage);
    final scroll = await _scrollable(_notesPage);
    if (scroll.pixels != scroll.minScrollExtent) scroll.jumpTo(scroll.minScrollExtent);
    await driver.binding.endOfFrame;
    await driver.widget('pinned fixture note at the top', _longNote, hittable: true, below: page);
  }

  Future<void> _revealRow(String title, WidgetMatch page) async {
    final owner = await driver.widget('screen for $title', page);
    final scroll = await _scrollable(page);
    final match = _row(title);
    var target = driver.find(match, below: owner);
    while (target == null && scroll.pixels < scroll.maxScrollExtent) {
      final next = scroll.pixels + scroll.viewportDimension * 0.75;
      scroll.jumpTo(next.clamp(0.0, scroll.maxScrollExtent));
      await driver.binding.endOfFrame;
      target = driver.find(match, below: owner);
    }
    target ??= await driver.widget(title, match, below: owner);
    await Scrollable.ensureVisible(target, alignment: 0.4);
    await driver.binding.endOfFrame;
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
    final page = await driver.widget('note editor', (widget) => widget is NoteEditorScreen);
    final element = await driver.widget(
      'document editor',
      (widget) => widget is editor.AppFlowyEditor,
      below: page,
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
    final search = await driver.widget('search page', (widget) => widget is SearchScreen);
    final input = await driver.widget(
      'search input',
      (widget) => widget is CupertinoTextField,
      below: search,
    );
    final field = input.widget as CupertinoTextField;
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
    await driver.widget(
      'applied search query',
      (widget) => SearchScreen.showsQuery(widget, query),
      below: search,
    );
    await driver.widget('search result', _longNote, hittable: true, below: search);
  }
}

bool _notesPage(Widget widget) => widget is NotesScreen;
bool _longNote(Widget widget) => widget is NoteRow && widget.note.id == benchLongNoteId;

WidgetMatch _row(String title) =>
    (widget) => widget is ListRow && widget.title == title;

WidgetMatch _text(String value) =>
    (widget) =>
        widget is Text && widget.data == value ||
        widget is lg.GlassMenuItem && widget.title == value;

WidgetMatch _semantics(String label) =>
    (widget) => widget is Semantics && widget.properties.label == label;

WidgetMatch _button(String label) =>
    (widget) =>
        widget is GlassIconButton && widget.label == label ||
        widget is BarIcon && widget.label == label;
