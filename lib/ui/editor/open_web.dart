import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import 'note_editor_screen.dart' deferred as editor;

bool _loaded = false;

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
  late final _load = editor.loadLibrary().then<void>((_) {
    _loaded = true;
  });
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
