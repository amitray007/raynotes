import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../../app.dart';
import '../../data/local_backups.dart';
import '../../data/backup.dart';
import '../../data/note_groups.dart';
import '../../data/preferences.dart';
import '../../theme/tokens.dart';
import '../backup_actions.dart';
import '../storage_screen.dart' show formatBytes;
import '../import_markdown.dart';
import '../widgets/dialogs.dart';
import '../widgets/inset_group.dart';
import 'page.dart';

String _backupDate(DateTime date) => DateFormat.yMMMd().add_jm().format(date);

class BackupPage extends StatelessWidget {
  const BackupPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final local = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return SettingsPage('Backup', [
      if (local)
        const InsetGroup(
          children: [
            DestinationRow(
              'Local Backup',
              CupertinoIcons.folder_fill,
              Color(0xffbd8e18),
              _LocalBackupPage(),
            ),
          ],
        ),
      InsetGroup(
        header: const SettingsSectionLabel('Backup Files'),
        footer: kIsWeb ? 'Web backups are manual.' : null,
        separatorIndent: 16,
        children: [
          StreamBuilder(
            stream: store.watchMeta<int>('backup.lastExport'),
            builder: (_, snap) => ListRow(
              title: 'Last Export',
              value: snap.data == null
                  ? 'Never'
                  : _backupDate(DateTime.fromMillisecondsSinceEpoch(snap.data!)),
              chevron: false,
            ),
          ),
          ListRow(title: 'Export Backup', onTap: () => exportBackup(context)),
          ListRow(title: 'Import Backup', onTap: () => importBackup(context)),
        ],
      ),
      InsetGroup(
        children: [ListRow(title: 'Import Markdown…', onTap: () => importMarkdownFiles(context))],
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
      title: 'Backup Folder',
      actions: const [
        MenuAction('pick', 'Choose Folder…', icon: CupertinoIcons.folder),
        MenuAction('app', 'Use App Folder', icon: CupertinoIcons.device_phone_portrait),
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
      if (mounted) await showNotice(context, title: 'Couldn’t Use Folder');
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
      if (mounted) await showNotice(context, title: 'Couldn’t Save Backup', message: e.message);
    } catch (_) {
      if (mounted) await showNotice(context, title: 'Couldn’t Save Backup');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    final store = AppScope.of(context).store;
    final omittedDrafts = _backups?.lastOmittedDrafts ?? 0;
    return SettingsPage('Local Backup', [
      InsetGroup(
        header: const SettingsSectionLabel('Schedule'),
        separatorIndent: 16,
        footer:
            _backups?.automaticError ??
            (omittedDrafts > 0
                ? backupDraftNotice(omittedDrafts)
                : 'Raynotes keeps the last $localBackupLimit backups on this device. '
                      'It checks the schedule when you use the app.'),
        children: [
          StreamBuilder(
            stream: store.watchBackupSchedule(),
            initialData: BackupSchedule.off,
            builder: (_, snap) => ListRow(
              title: 'Automatic Backup',
              value: snap.requireData.label,
              onTap: () => openSettingsPage(
                context,
                SelectionPage('Automatic Backup', store.watchBackupSchedule, snap.requireData, {
                  for (final option in BackupSchedule.values) option: option.label,
                }, store.setBackupSchedule),
              ),
            ),
          ),
        ],
      ),
      InsetGroup(
        separatorIndent: 16,
        footer: 'Choose a folder outside the app to keep backups when Raynotes is uninstalled.',
        children: [
          FutureBuilder(
            future: _folder,
            builder: (_, snap) => ListRow(
              title: 'Backup Folder',
              value: snap.data,
              onTap: _saving ? null : _chooseFolder,
            ),
          ),
          FutureBuilder(
            future: _size,
            builder: (_, snap) {
              final size = snap.data;
              return ListRow(
                title: size == null ? 'Backup Size' : noteCountLabel(size.notes),
                value: size != null
                    ? formatBytes(size.bytes)
                    : snap.hasError
                    ? 'Unavailable'
                    : '…',
                chevron: false,
              );
            },
          ),
          ListRow(
            title: 'Back Up Now',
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
          final status = snap.hasError
              ? 'Unavailable'
              : latest != null
              ? _backupDate(latest.createdAt)
              : snap.hasData
              ? 'Never'
              : null;
          return InsetGroup(
            separatorIndent: 16,
            children: [
              ListRow(title: 'Last Backup', value: status, chevron: false),
              ListRow(
                title: 'Restore From Backup',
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
      await restoreBackupFrom(context, action: 'Restore', read: () => widget.backups.read(file));
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPage('Restore From Backup', [
    FutureBuilder(
      future: _files,
      builder: (_, snap) => InsetGroup(
        separatorIndent: 16,
        children: [
          if (snap.hasError)
            const ListRow(title: 'Couldn’t List Backups', chevron: false)
          else if (!snap.hasData)
            const Center(child: CupertinoActivityIndicator())
          else if (snap.requireData.isEmpty)
            const ListRow(title: 'No Local Backups', chevron: false)
          else
            for (final file in snap.requireData)
              ListRow(
                title: DateFormat.yMMMd().add_jms().format(file.createdAt),
                onTap: _restoring ? null : () => _restore(file),
              ),
        ],
      ),
    ),
  ]);
}
