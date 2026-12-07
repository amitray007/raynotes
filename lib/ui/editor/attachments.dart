import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/note_content.dart';
import '../../platform/attachment_open.dart';
import '../../theme/tokens.dart';
import '../note_actions.dart';
import '../note_sharing.dart' show fileNameFor;
import '../widgets/action_menu.dart';
import '../widgets/dialogs.dart';
import 'editor_commands.dart';
import 'editor_surface.dart';

const _maxPhotoBytes = 1500 * 1024;
const _maxFileBytes = 10 * 1024 * 1024;

enum AttachSource { camera, photo, scan, record, file }

bool get canCaptureAttachments => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

List<MenuAction<AttachSource>> get attachmentSources => [
  if (canCaptureAttachments)
    const MenuAction(AttachSource.camera, 'Take Photo', icon: CupertinoIcons.camera),
  const MenuAction(AttachSource.photo, 'Choose Photo', icon: CupertinoIcons.photo),
  if (canCaptureAttachments) ...[
    const MenuAction(AttachSource.scan, 'Scan Documents', icon: CupertinoIcons.doc_text_viewfinder),
    const MenuAction(AttachSource.record, 'Record Audio', icon: CupertinoIcons.mic),
  ],
  const MenuAction(AttachSource.file, 'Attach File', icon: CupertinoIcons.doc),
];

Future<void> attach(
  BuildContext context,
  EditorState editor,
  AttachSource source,
  bool Function() placeCaret,
) async {
  final isPhoto = source == AttachSource.camera || source == AttachSource.photo;
  try {
    final pick = switch (source) {
      AttachSource.camera || AttachSource.photo => ImagePicker().pickImage(
        source: source == AttachSource.camera ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 80,
      ),
      AttachSource.file => _pickFile(),
      AttachSource.scan => _scanDocument(),
      AttachSource.record => _recordAudio(context),
    };
    final file = await pick;
    if (file == null || !context.mounted || editor.isDisposed) return;
    final limit = isPhoto ? _maxPhotoBytes : _maxFileBytes;
    if (await file.length() > limit) {
      if (context.mounted) {
        showToast(context, isPhoto ? 'Photo is too large' : 'File exceeds 10 MB');
      }
      return;
    }
    final bytes = await file.readAsBytes();
    if (!context.mounted || editor.isDisposed || !placeCaret()) return;
    if (isPhoto) {
      await insertImage(editor, base64Encode(bytes));
    } else {
      final attachment = NoteAttachment.fromBytes(file.name, bytes);
      await insertMediaBlock(
        editor,
        Node(type: attachmentBlockType, attributes: attachment.toAttributes()),
      );
    }
  } on PlatformException catch (error) {
    if (error.code == 'CANCELLED' || error.message == 'Operation cancelled') return;
    if (context.mounted) showToast(context, 'Couldn’t add attachment');
  } catch (_) {
    if (context.mounted) showToast(context, 'Couldn’t add attachment');
  }
}

Future<XFile?> _pickFile() async {
  final result = await FilePicker.platform.pickFiles(withData: false, withReadStream: kIsWeb);
  final file = result?.files.single;
  if (file == null) return null;
  if (!kIsWeb) return file.xFile;
  if (file.size > _maxFileBytes) throw StateError('File exceeds 10 MB');
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.readStream!) {
    bytes.add(chunk);
  }
  return XFile.fromData(bytes.takeBytes(), name: file.name);
}

Future<XFile?> _scanDocument() async {
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(documentFormats: {DocumentFormat.pdf}, pageLimit: 10),
  );
  try {
    final result = await scanner.scanDocument();
    final path = result.pdf?.uri;
    if (path == null || path.isEmpty) return null;
    final uri = Uri.tryParse(path);
    final file = File(uri?.scheme == 'file' ? uri!.toFilePath() : path);
    try {
      if (await file.length() > _maxFileBytes) throw StateError('Scan exceeds 10 MB');
      return XFile.fromData(await file.readAsBytes(), path: 'Scanned Document.pdf');
    } finally {
      if (await file.exists()) await file.delete();
    }
  } finally {
    await scanner.close();
  }
}

Future<XFile?> _recordAudio(BuildContext context) async {
  final recorder = AudioRecorder();
  Directory? directory;
  try {
    if (!await recorder.hasPermission()) {
      if (context.mounted) showToast(context, 'Microphone permission is required');
      return null;
    }
    directory = await (await getTemporaryDirectory()).createTemp('recording-');
    await recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 48000, numChannels: 1),
      path: '${directory.path}/Recording.m4a',
    );
    final save = context.mounted
        ? await showCupertinoDialog<bool>(
            context: context,
            builder: (_) => const _RecordingDialog(),
          )
        : null;
    if (save != true) {
      await recorder.cancel();
      return null;
    }
    final path = await recorder.stop();
    if (path == null) return null;
    return XFile.fromData(await File(path).readAsBytes(), path: path);
  } finally {
    await recorder.dispose();
    await directory?.delete(recursive: true);
  }
}

class _RecordingDialog extends StatefulWidget {
  const _RecordingDialog();

  @override
  State<_RecordingDialog> createState() => _RecordingDialogState();
}

class _RecordingDialogState extends State<_RecordingDialog> with WidgetsBindingObserver {
  late final Timer _limit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Save before the recording grows too large to keep in the note.
    _limit = Timer(const Duration(minutes: 5), () => _finish(true));
  }

  @override
  void dispose() {
    _limit.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _finish(false);
  }

  void _finish(bool save) {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop(save);
  }

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: const Text('Recording Audio'),
    actions: [
      CupertinoDialogAction(onPressed: () => _finish(false), child: const Text('Discard')),
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: () => _finish(true),
        child: const Text('Stop and Attach'),
      ),
    ],
  );
}

enum _FileAction { open, share, remove }

class AttachmentTile extends StatelessWidget {
  const AttachmentTile({super.key, required this.attachment, this.onRemove});

  final NoteAttachment attachment;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return ActionMenu<_FileAction>(
      border: editorOverlayBorder(context),
      surfaceColor: editorOverlayColor(context),
      actions: [
        MenuAction(
          _FileAction.open,
          kIsWeb ? 'Download' : 'Open',
          icon: kIsWeb ? CupertinoIcons.arrow_down_circle : CupertinoIcons.arrow_up_right_square,
        ),
        const MenuAction(_FileAction.share, 'Share', icon: CupertinoIcons.share),
        if (onRemove != null)
          const MenuAction(
            _FileAction.remove,
            'Remove Attachment',
            icon: CupertinoIcons.trash,
            destructive: true,
          ),
      ],
      onSelected: (action) {
        if (action == _FileAction.remove) {
          onRemove?.call();
        } else {
          _export(context, action);
        }
      },
      builder: (context, open) => CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: open,
        child: DecoratedBox(
          decoration: BoxDecoration(color: colors.cell, borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(CupertinoIcons.doc, color: colors.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attachment.name,
                        style: NotesText.subheadline.copyWith(color: colors.label),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        _fileSize(attachment.size),
                        style: NotesText.caption.copyWith(color: colors.secondaryLabel),
                      ),
                    ],
                  ),
                ),
                Icon(CupertinoIcons.ellipsis, size: 20, color: colors.secondaryLabel),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _export(BuildContext context, _FileAction action) async {
    if (!context.mounted) return;
    try {
      final bytes = attachment.decode();
      final name = fileNameFor(attachment.name);
      if (action == _FileAction.share) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(bytes, name: name)],
            fileNameOverrides: [name],
          ),
        );
      } else if (kIsWeb) {
        await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        if (!await attachmentOpens.open(name, bytes) && context.mounted) {
          showToast(context, 'No app can open this file');
        }
      } else {
        final directory = await (await getTemporaryDirectory()).createTemp('attachment-');
        final file = await File('${directory.path}/$name').writeAsBytes(bytes);
        final result = await OpenFilex.open(file.path);
        if (result.type != ResultType.done) {
          await directory.delete(recursive: true);
          if (context.mounted) showToast(context, 'No app can open this file');
        }
      }
    } catch (_) {
      if (context.mounted) showToast(context, 'Couldn’t open attachment');
    }
  }
}

String _fileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
