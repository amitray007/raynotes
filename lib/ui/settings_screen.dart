import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import '../sync/sync_engine.dart';
import '../theme/tokens.dart';
import 'widgets/dialogs.dart';
import 'widgets/inset_group.dart';
import 'widgets/notes_page.dart';

const _sortLabels = {
  NoteSort.dateEdited: 'Date Edited',
  NoteSort.dateCreated: 'Date Created',
  NoteSort.title: 'Title',
};

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SyncSettings? _settings;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppScope.of(context).sync.settings().then((s) {
      if (mounted) setState(() => _settings = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final colors = NotesColors.of(context);
    final settings = _settings ?? const SyncSettings(endpoint: '', token: '');
    return NotesPage(
      title: 'Settings',
      slivers: [
        SliverToBoxAdapter(
          child: ValueListenableBuilder<SyncStatus>(
            valueListenable: scope.sync.status,
            builder: (context, status, _) => InsetGroup(
              header: const SectionHeader(title: 'Sync'),
              footer: _statusText(status),
              separatorIndent: 16,
              children: [
                ListRow(
                  title: 'Server',
                  value: settings.endpoint.isEmpty
                      ? 'Not Set'
                      : Uri.tryParse(settings.endpoint)?.host,
                  onTap: () => _editSetting(
                    title: 'Sync Server',
                    message: 'The address of your Raynotes sync Worker.',
                    initial: settings.endpoint,
                    placeholder: 'https://notes.example.workers.dev',
                    apply: (v) => SyncSettings(endpoint: v, token: settings.token),
                  ),
                ),
                ListRow(
                  title: 'Token',
                  value: settings.token.isEmpty ? 'Not Set' : '••••••',
                  onTap: () => _editSetting(
                    title: 'Sync Token',
                    message: 'The token you set on the Worker.',
                    initial: '',
                    placeholder: 'Token',
                    apply: (v) => SyncSettings(endpoint: settings.endpoint, token: v),
                  ),
                ),
                ListRow(
                  title: 'Sync Now',
                  titleColor: settings.complete ? colors.accent : colors.tertiaryLabel,
                  chevron: false,
                  trailing: status.phase == SyncPhase.syncing
                      ? const CupertinoActivityIndicator()
                      : null,
                  onTap: settings.complete ? scope.sync.syncNow : null,
                ),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: StreamBuilder<GlassStylePref>(
            stream: scope.store.watchGlassStyle(),
            builder: (context, styleSnap) => StreamBuilder<bool>(
              stream: scope.store.watchReduceTransparency(),
              builder: (context, reduceSnap) => InsetGroup(
                header: const SectionHeader(title: 'Appearance'),
                separatorIndent: 16,
                children: [
                  ListRow(
                    title: 'Style',
                    value: (styleSnap.data ?? GlassStylePref.glass).label,
                    onTap: () => _pickGlassStyle(styleSnap.data ?? GlassStylePref.glass),
                  ),
                  ListRow(
                    title: 'Reduce Transparency',
                    chevron: false,
                    trailing: CupertinoSwitch(
                      value: reduceSnap.data ?? false,
                      activeTrackColor: colors.accent,
                      onChanged: scope.store.setReduceTransparency,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: StreamBuilder<NoteSort>(
            stream: scope.store.watchSort(),
            builder: (context, sortSnap) => StreamBuilder<NewNoteStyle>(
              stream: scope.store.watchNewNoteStyle(),
              builder: (context, styleSnap) => InsetGroup(
                header: const SectionHeader(title: 'Notes'),
                separatorIndent: 16,
                children: [
                  ListRow(
                    title: 'Sort Notes By',
                    value: _sortLabels[sortSnap.data ?? NoteSort.dateEdited],
                    onTap: () => _pickSort(sortSnap.data ?? NoteSort.dateEdited),
                  ),
                  ListRow(
                    title: 'New Notes Start With',
                    value: (styleSnap.data ?? NewNoteStyle.title).label,
                    onTap: () => _pickStyle(styleSnap.data ?? NewNoteStyle.title),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SliverToBoxAdapter(
          child: InsetGroup(
            header: SectionHeader(title: 'About'),
            footer: 'Raynotes stores notes on this device and syncs them through your own Cloudflare R2 bucket. Set in Inter (SIL Open Font License).',
            separatorIndent: 16,
            children: [ListRow(title: 'Version', value: '0.1.0', chevron: false)],
          ),
        ),
      ],
    );
  }

  String _statusText(SyncStatus status) {
    final last = status.lastSyncedAt == null
        ? null
        : DateFormat('d MMM, HH:mm')
              .format(DateTime.fromMillisecondsSinceEpoch(status.lastSyncedAt!));
    return switch (status.phase) {
      SyncPhase.off => 'Sync is off. Add a server and a token to sync notes between your devices.',
      SyncPhase.syncing => 'Syncing…',
      SyncPhase.failed => 'Sync failed: ${status.error}',
      SyncPhase.idle => last == null ? 'Sync is on.' : 'Last synced $last.',
    };
  }

  Future<void> _editSetting({
    required String title,
    required String message,
    required String initial,
    required String placeholder,
    required SyncSettings Function(String value) apply,
  }) async {
    final sync = AppScope.of(context).sync;
    final value = await promptForText(
      context,
      title: title,
      message: message,
      initial: initial,
      placeholder: placeholder,
    );
    if (value == null) return;
    final next = apply(value.trim());
    setState(() => _settings = next);
    await sync.saveSettings(next);
  }

  Future<void> _pickSort(NoteSort current) async {
    final store = AppScope.of(context).store;
    final choice = await showActionMenu<NoteSort>(
      context,
      title: 'Sort Notes By',
      actions: [
        for (final entry in _sortLabels.entries)
          MenuAction(entry.key, entry.value, checked: entry.key == current),
      ],
    );
    if (choice != null) await store.setSort(choice);
  }

  Future<void> _pickGlassStyle(GlassStylePref current) async {
    final store = AppScope.of(context).store;
    final choice = await showActionMenu<GlassStylePref>(
      context,
      title: 'Style',
      actions: [
        for (final style in GlassStylePref.values)
          MenuAction(style, style.label, checked: style == current),
      ],
    );
    if (choice != null) await store.setGlassStyle(choice);
  }

  Future<void> _pickStyle(NewNoteStyle current) async {
    final store = AppScope.of(context).store;
    final choice = await showActionMenu<NewNoteStyle>(
      context,
      title: 'New Notes Start With',
      actions: [
        for (final style in NewNoteStyle.values)
          MenuAction(style, style.label, checked: style == current),
      ],
    );
    if (choice != null) await store.setNewNoteStyle(choice);
  }
}
