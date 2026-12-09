import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassSwitch;

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/local_backups.dart';
import '../../data/backup.dart';
import '../../data/preferences.dart';
import '../../theme/tokens.dart';
import '../backup_actions.dart';
import '../import_markdown.dart';
import '../widgets/dialogs.dart';
import '../widgets/inset_group.dart';
import 'page.dart';

String _backupDate(BuildContext context, DateTime date) =>
    context.dateFormat('yMMMd').add_jm().format(date);

class BackupPage extends StatelessWidget {
  const BackupPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final local = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return SettingsPage(context.l10n.backup, [
      if (local)
        InsetGroup(
          children: [
            DestinationRow(
              context.l10n.localBackup,
              CupertinoIcons.folder_fill,
              Color(0xffbd8e18),
              _LocalBackupPage(),
            ),
          ],
        ),
      InsetGroup(
        header: SettingsSectionLabel(context.l10n.backupFiles),
        footer: kIsWeb ? context.l10n.webBackupsAreManual : null,
        separatorIndent: 16,
        children: [
          StreamBuilder(
            stream: store.watchMeta<int>('backup.lastExport'),
            builder: (_, snap) => ListRow(
              title: context.l10n.lastExport,
              value: snap.data == null
                  ? context.l10n.never
                  : _backupDate(context, DateTime.fromMillisecondsSinceEpoch(snap.data!)),
              chevron: false,
            ),
          ),
          ListRow(title: context.l10n.exportBackup, onTap: () => exportBackup(context)),
          ListRow(title: context.l10n.importBackup, onTap: () => importBackup(context)),
        ],
      ),
      InsetGroup(
        children: [
          ListRow(title: context.l10n.importMarkdown, onTap: () => importMarkdownFiles(context)),
        ],
      ),
    ]);
  }
}

class _LocalBackupPage extends StatefulWidget {
  const _LocalBackupPage();

  @override
  State<_LocalBackupPage> createState() => _LocalBackupPageState();
}

class _LocalBackupPageState extends State<_LocalBackupPage> {
  LocalBackups? _backups;
  Future<List<LocalBackup>>? _files;
  Future<({int notes, int bytes})>? _size;
  Future<String>? _folder;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final backups = localBackups(AppScope.of(context).store);
    if (identical(backups, _backups)) return;
    _backups?.revision.removeListener(_reload);
    _backups = backups;
    _files = backups.list();
    _folder = backups.destinationLabel();
    _size = backupSize(AppScope.of(context).store);
    backups.revision.addListener(_reload);
  }

  @override
  void dispose() {
    _backups?.revision.removeListener(_reload);
    super.dispose();
  }

  void _reload() => setState(() {
    _files = _backups!.list();
    _folder = _backups!.destinationLabel();
    _size = backupSize(AppScope.of(context).store);
  });

  Future<void> _chooseFolder() async {
    final choice = await showActionMenu<String>(
      context,
      title: context.l10n.backupFolder,
      actions: [
        MenuAction('pick', context.l10n.chooseFolder, icon: CupertinoIcons.folder),
        MenuAction('app', context.l10n.useAppFolder, icon: CupertinoIcons.device_phone_portrait),
      ],
    );
    if (choice == null || !mounted) return;
    setState(() => _saving = true);
    try {
      if (choice == 'pick') {
        await _backups!.chooseFolder();
      } else {
        await _backups!.useAppFolder();
      }
    } catch (_) {
      if (mounted) await showNotice(context, title: context.l10n.couldntUseFolder);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _backupNow() async {
    setState(() => _saving = true);
    try {
      final saved = await _backups!.backupNow(DateTime.now());
      if (mounted) await announceBackupSaved(context, saved.omittedDrafts);
    } on FormatException catch (e) {
      if (mounted) {
        await showNotice(
          context,
          title: context.l10n.couldntSaveBackup,
          message: backupErrorText(context.l10n, e.message),
        );
      }
    } catch (_) {
      if (mounted) await showNotice(context, title: context.l10n.couldntSaveBackup);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final store = AppScope.of(context).store;
    return SettingsPage(context.l10n.localBackup, [
      InsetGroup(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: colors.accent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      CupertinoIcons.folder_fill,
                      color: const Color(0xffffffff),
                      size: 37,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  context.l10n.localBackup,
                  style: NotesText.title2.copyWith(color: colors.label),
                ),
                const SizedBox(height: 6),
                Text(
                  context.l10n.localBackupIntro,
                  style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                ),
              ],
            ),
          ),
        ],
      ),
      StreamBuilder(
        stream: store.watchBackupSchedule(),
        initialData: BackupSchedule.off,
        builder: (_, snap) {
          final schedule = snap.requireData;
          final automatic = schedule != BackupSchedule.off;
          return InsetGroup(
            separatorIndent: 16,
            footer: [
              context.l10n.localBackupRetention(localBackupLimit),
              ?_backups?.automaticError,
            ].join('\n'),
            children: [
              ListRow(
                title: context.l10n.automaticBackup,
                chevron: false,
                trailing: GlassSwitch(
                  semanticLabel: context.l10n.automaticBackup,
                  activeColor: CupertinoColors.systemGreen,
                  value: automatic,
                  onChanged: _saving
                      ? null
                      : (on) =>
                            store.setBackupSchedule(on ? BackupSchedule.daily : BackupSchedule.off),
                ),
              ),
              if (automatic)
                ListRow(
                  title: context.l10n.schedule,
                  value: schedule.localizedLabel(context.l10n),
                  onTap: () => openSettingsPage(
                    context,
                    SelectionPage(context.l10n.schedule, store.watchBackupSchedule, schedule, {
                      BackupSchedule.daily: context.l10n.daily,
                      BackupSchedule.weekly: context.l10n.weekly,
                    }, store.setBackupSchedule),
                  ),
                ),
            ],
          );
        },
      ),
      InsetGroup(
        separatorIndent: 16,
        footer: context.l10n.chooseAFolderOutsideTheAppToMessage,
        children: [
          FutureBuilder(
            future: _folder,
            builder: (_, snap) => ListRow(
              title: context.l10n.backupFolder,
              value: snap.data,
              onTap: _saving ? null : _chooseFolder,
            ),
          ),
          FutureBuilder(
            future: _size,
            builder: (_, snap) {
              final size = snap.data;
              return ListRow(
                title: size == null ? context.l10n.backupSize : context.l10n.noteCount(size.notes),
                value: size != null
                    ? formatBytes(size.bytes, context.l10n)
                    : snap.hasError
                    ? context.l10n.unavailable
                    : '…',
                chevron: false,
              );
            },
          ),
          ListRow(
            title: context.l10n.backUpNow,
            chevron: false,
            titleColor: _saving ? colors.secondaryLabel : colors.accent,
            trailing: _saving ? const CupertinoActivityIndicator() : null,
            onTap: _saving ? null : _backupNow,
          ),
        ],
      ),
      FutureBuilder(
        future: _files,
        builder: (_, snap) {
          final latest = snap.data?.firstOrNull;
          final omittedDrafts = latest?.omittedDrafts ?? 0;
          final status = snap.hasError
              ? context.l10n.unavailable
              : latest != null
              ? _backupDate(context, latest.createdAt)
              : snap.hasData
              ? context.l10n.never
              : null;
          return InsetGroup(
            separatorIndent: 16,
            footer: [
              if (omittedDrafts > 0) backupDraftNotice(context.l10n, omittedDrafts),
              context.l10n.localBackupRestoreHelp,
            ].join('\n'),
            children: [
              ListRow(title: context.l10n.lastBackup, value: status, chevron: false),
              ListRow(
                title: context.l10n.restoreFromBackup,
                onTap: () => openSettingsPage(context, _RestorePage(_backups!)),
              ),
            ],
          );
        },
      ),
    ]);
  }
}

class _RestorePage extends StatefulWidget {
  const _RestorePage(this.backups);

  final LocalBackups backups;

  @override
  State<_RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<_RestorePage> {
  late var _files = widget.backups.list();
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    widget.backups.revision.addListener(_reload);
  }

  @override
  void dispose() {
    widget.backups.revision.removeListener(_reload);
    super.dispose();
  }

  void _reload() => setState(() => _files = widget.backups.list());

  Future<void> _restore(LocalBackup file) async {
    setState(() => _restoring = true);
    try {
      await restoreBackupFrom(
        context,
        title: context.l10n.restoreBackupPrompt,
        open: () => widget.backups.openRead(file),
      );
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPage(context.l10n.restoreFromBackup, [
    FutureBuilder(
      future: _files,
      builder: (_, snap) => InsetGroup(
        separatorIndent: 16,
        children: [
          if (snap.hasError)
            ListRow(title: context.l10n.couldntListBackups, chevron: false)
          else if (!snap.hasData)
            const Center(child: CupertinoActivityIndicator())
          else if (snap.requireData.isEmpty)
            ListRow(title: context.l10n.noLocalBackups, chevron: false)
          else
            for (final file in snap.requireData)
              ListRow(
                title: context.dateFormat('yMMMd').add_jms().format(file.createdAt),
                subtitle: file.omittedDrafts == 0
                    ? null
                    : backupDraftNotice(context.l10n, file.omittedDrafts),
                onTap: _restoring ? null : () => _restore(file),
              ),
        ],
      ),
    ),
  ]);
}
