import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:web/web.dart' as web;

import '../../l10n/strings.dart';
import 'note_editor_screen.dart' deferred as editor;

bool _loaded = false;
Future<void>? _loading;

Future<void> _loadEditor() => _loading ??= editor
    .loadLibrary()
    .then<void>((_) {
      _loaded = true;
    })
    .whenComplete(() {
      _loading = null;
    });

void prefetchEditor({required bool whenIdle}) {
  if (_loaded || _loading != null) return;
  if (!whenIdle) {
    // A real open can retry after a speculative load fails.
    _loadEditor().ignore();
    return;
  }
  void start() => prefetchEditor(whenIdle: false);

  if (web.window.getProperty<JSAny?>('requestIdleCallback'.toJS).isA<JSFunction>()) {
    web.window.requestIdleCallback(((web.IdleDeadline _) => start()).toJS);
  } else {
    SchedulerBinding.instance.scheduleTask(start, Priority.idle);
  }
}

Widget buildNoteEditor(String noteId, {required bool isNew, Future<void> Function()? create}) =>
    _loaded ? _editor(noteId, isNew, create) : _LoadingEditor(noteId, isNew, create);

Widget _editor(String noteId, bool isNew, Future<void> Function()? create) =>
    editor.NoteEditorScreen(noteId: noteId, isNew: isNew, created: create?.call());

class _LoadingEditor extends StatefulWidget {
  const _LoadingEditor(this.noteId, this.isNew, this.create);

  final String noteId;
  final bool isNew;
  final Future<void> Function()? create;

  @override
  State<_LoadingEditor> createState() => _LoadingEditorState();
}

class _LoadingEditorState extends State<_LoadingEditor> {
  late final _load = _loadEditor();
  Widget? _page;

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _load,
    builder: (context, snapshot) {
      if (_page case final page?) return page;
      if (snapshot.connectionState == ConnectionState.done &&
          !snapshot.hasError &&
          ModalRoute.of(context)?.isActive == true) {
        return _page = _editor(widget.noteId, widget.isNew, widget.create);
      }
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: snapshot.hasError
              ? Text(context.l10n.couldntOpenThisItem)
              : Semantics(
                  label: context.l10n.loadingNote,
                  liveRegion: true,
                  child: const CupertinoActivityIndicator(),
                ),
        ),
      );
    },
  );
}
