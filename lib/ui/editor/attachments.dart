import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';

import '../../app.dart';
import '../../data/blobs/binary_resolver.dart';
import '../../data/blobs/blob_store.dart';
import '../../l10n/strings.dart';
import '../../data/note_content.dart';
import '../../platform/attachment_capture_stub.dart'
    if (dart.library.js_interop) '../../platform/attachment_capture_web.dart';
import '../../platform/attachment_open.dart';
import '../../platform/attachment_web_stub.dart'
    if (dart.library.js_interop) '../../platform/attachment_web.dart';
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

typedef AttachmentCapture = ({bool camera, bool microphone});

AttachmentCapture get nativeAttachmentCapture {
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  return (camera: android, microphone: android);
}

Stream<AttachmentCapture> watchAttachmentCapture() => watchWebCapture();

List<MenuAction<AttachSource>> attachmentSources(
  BuildContext context, {
  AttachmentCapture? capture,
}) {
  final supported = capture ?? nativeAttachmentCapture;
  return [
    if (supported.camera)
      MenuAction(AttachSource.camera, context.l10n.takePhoto, icon: CupertinoIcons.camera),
    MenuAction(AttachSource.photo, context.l10n.choosePhoto, icon: CupertinoIcons.photo),
    if (supported.camera)
      MenuAction(
        AttachSource.scan,
        context.l10n.scanDocuments,
        icon: CupertinoIcons.doc_text_viewfinder,
      ),
    if (supported.microphone)
      MenuAction(AttachSource.record, context.l10n.recordAudio, icon: CupertinoIcons.mic),
    MenuAction(AttachSource.file, context.l10n.attachFile, icon: CupertinoIcons.doc),
  ];
}

Future<void> attach(
  BuildContext context,
  EditorState editor,
  AttachSource source,
  bool Function() placeCaret,
  BinaryWriter writeBinary,
) async {
  final isPhoto = source == AttachSource.camera || source == AttachSource.photo;
  try {
    final pick = switch (source) {
      AttachSource.camera when kIsWeb => captureWebPhoto(context, scan: false),
      AttachSource.camera || AttachSource.photo => ImagePicker().pickImage(
        source: source == AttachSource.camera ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 80,
      ),
      AttachSource.file => _pickFile(),
      AttachSource.scan when kIsWeb => captureWebPhoto(context, scan: true),
      AttachSource.scan => _scanDocument(context.l10n.scannedDocument),
      AttachSource.record when kIsWeb => captureWebAudio(
        () => _confirmRecording(context),
        _maxFileBytes,
      ),
      AttachSource.record => _recordAudio(context),
    };
    final file = await pick;
    if (file == null || !context.mounted || editor.isDisposed) return;
    final limit = isPhoto ? _maxPhotoBytes : _maxFileBytes;
    if (await file.length() > limit) throw const BlobTooLarge();
    final bytes = await file.readAsBytes();
    if (bytes.length > limit) throw const BlobTooLarge();
    if (!context.mounted || editor.isDisposed) return;
    if (isPhoto) {
      final photo = await writeBinary(bytes);
      if (context.mounted && !editor.isDisposed && placeCaret()) await insertImage(editor, photo);
    } else {
      final attachment = await NoteAttachment.write(file.name, bytes, writeBinary);
      if (!context.mounted || editor.isDisposed || !placeCaret()) return;
      await insertMediaBlock(
        editor,
        Node(type: attachmentBlockType, attributes: attachment.toAttributes()),
      );
    }
  } on BlobTooLarge {
    if (context.mounted) {
      showToast(context, isPhoto ? context.l10n.photoIsTooLarge : context.l10n.fileExceeds10Mb);
    }
  } on PlatformException catch (error) {
    if (error.code == 'CANCELLED' || error.message == 'Operation cancelled') return;
    if (context.mounted) {
      showToast(
        context,
        error.code == 'MICROPHONE_PERMISSION'
            ? context.l10n.microphonePermissionIsRequired
            : context.l10n.couldntAddAttachment,
      );
    }
  } catch (_) {
    if (context.mounted) showToast(context, context.l10n.couldntAddAttachment);
  }
}

Future<XFile?> _pickFile() async {
  final file = await FilePicker.pickFile();
  if (file == null) return null;
  if (!kIsWeb) return file.xFile;
  try {
    if (file.lengthSync() case final size? when size > _maxFileBytes) {
      throw const BlobTooLarge();
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.readAsByteStream()) {
      if (bytes.length + chunk.length > _maxFileBytes) throw const BlobTooLarge();
      bytes.add(chunk);
    }
    return XFile.fromData(bytes.takeBytes(), name: file.name);
  } finally {
    releasePickedAttachment(file.uri);
  }
}

Future<XFile?> _scanDocument(String name) async {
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
      if (await file.length() > _maxFileBytes) throw const BlobTooLarge();
      return XFile.fromData(await file.readAsBytes(), path: '$name.pdf');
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
      if (context.mounted) showToast(context, context.l10n.microphonePermissionIsRequired);
      return null;
    }
    directory = await (await getTemporaryDirectory()).createTemp('recording-');
    await recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 48000, numChannels: 1),
      path: '${directory.path}/Recording.m4a',
    );
    if (!context.mounted || !await _confirmRecording(context)) {
      await recorder.cancel();
      return null;
    }
    final path = await recorder.stop();
    if (path == null) return null;
    final file = File(path);
    if (await file.length() > _maxFileBytes) throw const BlobTooLarge();
    return XFile.fromData(await file.readAsBytes(), path: path);
  } finally {
    await recorder.dispose();
    await directory?.delete(recursive: true);
  }
}

Future<bool> _confirmRecording(BuildContext context) async =>
    context.mounted &&
    await showCupertinoDialog<bool>(context: context, builder: (_) => const _RecordingDialog()) ==
        true;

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
    title: Text(context.l10n.recordingAudio),
    actions: [
      CupertinoDialogAction(onPressed: () => _finish(false), child: Text(context.l10n.discard)),
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: () => _finish(true),
        child: Text(context.l10n.stopAndAttach),
      ),
    ],
  );
}

enum _FileAction { open, play, share, remove }

class AttachmentTile extends StatelessWidget {
  const AttachmentTile({super.key, required this.attachment, this.onRemove});

  final NoteAttachment attachment;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final download = kIsWeb && webAttachmentPreviewType(attachment.name) == null;
    return ActionMenu<_FileAction>(
      border: editorOverlayBorder(context),
      surfaceColor: editorOverlayColor(context),
      actions: [
        MenuAction(
          _FileAction.open,
          download ? context.l10n.download : context.l10n.open,
          icon: download ? CupertinoIcons.arrow_down_circle : CupertinoIcons.arrow_up_right_square,
        ),
        if (kIsWeb && webAttachmentPlaybackType(attachment.name) != null)
          MenuAction(_FileAction.play, context.l10n.playAudio, icon: CupertinoIcons.play_circle),
        MenuAction(_FileAction.share, context.l10n.share, icon: CupertinoIcons.share),
        if (onRemove != null)
          MenuAction(
            _FileAction.remove,
            context.l10n.removeAttachment,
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
                        formatBytes(attachment.size, context.l10n),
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
      final name = fileNameFor(attachment.name, context.l10n);
      final loading = attachment.load(AppScope.binariesOf(context));
      if (action == _FileAction.open &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android) {
        if (!await attachmentOpens.open(name, loading) && context.mounted) {
          showToast(context, context.l10n.noAppCanOpenThisFile);
        }
        return;
      }
      final previewType = switch (action) {
        _FileAction.open => webAttachmentPreviewType(attachment.name),
        _FileAction.play => webAttachmentPlaybackType(attachment.name),
        _ => null,
      };
      if (previewType != null) {
        await openWebAttachment(name, previewType, loading, () => context.mounted);
        return;
      }
      final bytes = await loading;
      if (!context.mounted) return;
      if (action == _FileAction.share) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile.fromData(bytes, name: name)],
            fileNameOverrides: [name],
          ),
        );
      } else if (kIsWeb) {
        downloadAttachment(name, bytes);
      } else {
        showToast(context, context.l10n.noAppCanOpenThisFile);
      }
    } catch (_) {
      if (context.mounted) showToast(context, context.l10n.couldntOpenAttachment);
    }
  }
}
