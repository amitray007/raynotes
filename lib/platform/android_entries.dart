import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;

import '../l10n/strings.dart';
import '../app.dart';
import '../data/blobs/blob_store.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import '../data/store.dart';
import '../ui/note_actions.dart';
import '../ui/notes_screen.dart';
import '../ui/widgets/dialogs.dart';
import '../ui/widgets/chrome_bar.dart';
import 'share_payload.dart';
import 'widget_snapshot.dart';

const _channel = MethodChannel('raynotes/android');
const _widgetPickerRoute = 'android-widget-selection';

class AndroidEntries extends StatefulWidget {
  const AndroidEntries({
    super.key,
    required this.navigator,
    required this.store,
    required this.locked,
    required this.child,
  });
  final GlobalKey<NavigatorState> navigator;
  final NotesStore store;
  final bool locked;
  final Widget child;

  @override
  State<AndroidEntries> createState() => _AndroidEntriesState();
}

class _AndroidEntriesState extends State<AndroidEntries> with WidgetsBindingObserver {
  final _subscriptions = <StreamSubscription<Object?>>[];
  Timer? _debounce;
  VoidCallback? _scheduleWidgetSnapshot;
  late AppLocalizations _widgetStrings;
  var _selectionGeneration = 0;
  var _reading = false;
  var _signalled = true;
  Map<Object?, Object?>? _entry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'selectionsChanged') await _listenForWidgetChanges();
      if (call.method == 'entryAvailable') {
        widget.navigator.currentState?.popUntil(
          (route) => route.settings.name != _widgetPickerRoute,
        );
        // A keyboard left open in the previous note must release its text client
        // before Android brings the external compose action to the foreground.
        if (call.arguments == 'newNote') FocusManager.instance.primaryFocus?.unfocus();
        _wake();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_listenForWidgetChanges());
      _wake();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _widgetStrings = context.l10n;
    _scheduleWidgetSnapshot?.call();
  }

  @override
  void didUpdateWidget(AndroidEntries oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.locked && !widget.locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _wake());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _wake());
    }
  }

  bool get _ready =>
      mounted &&
      !widget.locked &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  void _wake() {
    _signalled = true;
    if (_ready && !_reading) unawaited(_drain());
  }

  Future<void> _drain() async {
    _reading = true;
    try {
      while (_ready) {
        _signalled = false;
        try {
          _entry ??= await _channel.invokeMapMethod<Object?, Object?>('nextEntry');
          if (!_ready) break;
          final entry = _entry;
          if (entry == null) {
            if (_signalled) continue;
            break;
          }
          final context = widget.navigator.currentState?.overlay?.context;
          if (context == null || !context.mounted) break;
          _entry = null;
          await _route(context, entry);
        } catch (error, stack) {
          FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stack));
          final context = mounted ? widget.navigator.currentState?.overlay?.context : null;
          if (_ready && context != null && context.mounted) {
            await showNotice(context, title: context.l10n.couldntOpenThisItem);
          }
        }
      }
    } finally {
      _reading = false;
    }
  }

  Future<void> _route(BuildContext context, Map<Object?, Object?> entry) async {
    final store = widget.store;
    final id = entry['id'] as String?;
    switch (entry['action']) {
      case 'newNote':
        FocusManager.instance.primaryFocus?.unfocus();
        unawaited(createAndOpenNote(context));
      case 'note':
        if (id != null) unawaited(openNote(context, id));
      case 'folder':
        final folder = id == null ? null : await store.folder(id);
        if (folder != null && folder.visible && context.mounted) {
          unawaited(Navigator.of(context).push(notesRoute(FolderScope(folder))));
        }
      case 'pickNote':
      case 'pickFolder':
        final String? target;
        if (entry['action'] == 'pickFolder') {
          final folders = await store.folders();
          if (!context.mounted) return;
          target = await _choose(context, context.l10n.chooseAFolder, [
            for (final f in folders) (f.id, f.localizedName(context.l10n)),
          ], configuring: true);
        } else {
          target = await _chooseNote(context);
        }
        if (target != null) {
          await _channel.invokeMethod<void>('select', {'widget': entry['widget'], 'id': target});
        }
      case 'share':
        final List<Map<String, Object?>> blocks;
        try {
          blocks = await shareBlocks(entry, binaries: store.binaries);
        } on BlobTooLarge {
          if (context.mounted) showToast(context, context.l10n.photoIsTooLarge);
          return;
        }
        if (blocks.isEmpty || !context.mounted) return;
        final choice = await _choose(context, context.l10n.saveToRaynotes, [
          ('new', context.l10n.newNote),
          ('add', context.l10n.addToNote),
        ], compact: true);
        if (choice == null || !context.mounted) return;
        final Note? result;
        if (choice == 'new') {
          result = await store.createNote(
            document: {
              'document': {'type': 'page', 'children': blocks},
            },
          );
        } else {
          final target = await _chooseNote(context, writableOnly: true);
          if (target == null) return;
          result = await store.editWritableDocument(target, (doc) => appendShare(doc, blocks));
        }
        if (!context.mounted) return;
        if (result == null) {
          await showNotice(context, title: context.l10n.thisNoteCanNoLongerBeEdited);
        } else {
          AppScope.of(context).sync.noteLocalChange();
          unawaited(openNote(context, result.id));
        }
    }
  }

  Future<String?> _chooseNote(BuildContext context, {bool writableOnly = false}) async {
    final notes =
        (await widget.store.watchNotes().first)
            .where((n) => !writableOnly || (!n.locked && !n.readOnly))
            .toList()
          ..sort((a, b) => b.editedAt.compareTo(a.editedAt));
    if (!context.mounted) return null;
    if (notes.isEmpty) {
      await showNotice(
        context,
        title: writableOnly ? context.l10n.noEditableNotes : context.l10n.noNotesYet,
      );
      return null;
    }
    return _choose(context, writableOnly ? context.l10n.addToNote : context.l10n.chooseANote, [
      for (final n in notes) (n.id, n.title.isEmpty ? context.l10n.newNote : n.title),
    ], configuring: !writableOnly);
  }

  Future<void> _listenForWidgetChanges() async {
    final generation = ++_selectionGeneration;
    _scheduleWidgetSnapshot = null;
    _debounce?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    final selected = await _channel.invokeMapMethod<String, Object?>('selections');
    if (!mounted || generation != _selectionGeneration) return;
    final ids = (selected?['notes'] as List? ?? []).whereType<String>().toSet();
    final folderIds = (selected?['folders'] as List? ?? []).whereType<String>().toSet();
    if (ids.isEmpty && folderIds.isEmpty) return;
    List<Note>? notes;
    List<Folder>? folders = folderIds.isEmpty ? [] : null;
    bool? appLocked;
    void schedule() {
      _debounce?.cancel();
      if (appLocked == null || notes == null || folders == null) return;
      _debounce = Timer(const Duration(milliseconds: 150), () {
        if (!mounted || generation != _selectionGeneration) return;
        final json = widgetSnapshot(
          notes: notes!,
          folders: folders!,
          noteIds: ids,
          folderIds: folderIds,
          appLocked: appLocked!,
          strings: _widgetStrings,
        );
        unawaited(_channel.invokeMethod<void>('snapshot', json));
      });
    }

    _scheduleWidgetSnapshot = schedule;
    _subscriptions.add(
      widget.store.watchAppLock().listen((on) {
        appLocked = on;
        schedule();
      }),
    );
    _subscriptions.add(
      widget.store.watchNotes().listen((value) {
        notes = value;
        schedule();
      }),
    );
    if (folderIds.isNotEmpty) {
      _subscriptions.add(
        widget.store.watchFolders().listen((value) {
          folders = value;
          schedule();
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    _debounce?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<String?> _choose(
  BuildContext context,
  String title,
  List<(String, String)> rows, {
  bool compact = false,
  bool configuring = false,
}) {
  chromeBar.hide(true);
  return lg.GlassModalSheet.show<String>(
    context: context,
    routeSettings: configuring ? const RouteSettings(name: _widgetPickerRoute) : null,
    quality: lg.GlassQuality.minimal,
    surfaceStyle: lg.GlassAccessibilityData.of(context).reduceTransparency
        ? lg.GlassSurfaceStyle.solid
        : lg.GlassSurfaceStyle.glass,
    detents: compact
        ? const {lg.GlassSheetDetent.fitted}
        : const {lg.GlassSheetDetent.medium, lg.GlassSheetDetent.large},
    builder: (sheet) {
      final heading = Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(title, style: CupertinoTheme.of(sheet).textTheme.navTitleTextStyle),
      );
      Widget row((String, String) option) => lg.GlassListTile(
        title: Text(option.$2, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => Navigator.pop(sheet, option.$1),
      );
      if (compact) {
        return Column(mainAxisSize: MainAxisSize.min, children: [heading, ...rows.map(row)]);
      }
      return Column(
        children: [
          heading,
          Expanded(
            child: ListView.builder(itemCount: rows.length, itemBuilder: (_, i) => row(rows[i])),
          ),
        ],
      );
    },
  ).whenComplete(() => chromeBar.hide(false));
}
