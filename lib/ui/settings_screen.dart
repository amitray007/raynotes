import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:package_info_plus/package_info_plus.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import '../sync/sync_engine.dart';
import '../theme/tokens.dart';
import 'widgets/action_menu.dart';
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
                  _picker<GlassStylePref>(
                    title: 'Style',
                    current: styleSnap.data ?? GlassStylePref.glass,
                    options: {for (final v in GlassStylePref.values) v: v.label},
                    onSelected: scope.store.setGlassStyle,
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
                  _picker<NoteSort>(
                    title: 'Sort Notes By',
                    current: sortSnap.data ?? NoteSort.dateEdited,
                    options: _sortLabels,
                    onSelected: scope.store.setSort,
                  ),
                  _picker<NewNoteStyle>(
                    title: 'New Notes Start With',
                    current: styleSnap.data ?? NewNoteStyle.title,
                    options: {for (final v in NewNoteStyle.values) v: v.label},
                    onSelected: scope.store.setNewNoteStyle,
                  ),
                ],
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: InsetGroup(
            header: SectionHeader(title: 'About'),
            footer: 'Raynotes stores notes on this device and syncs them through your own Cloudflare R2 bucket. Set in Inter (SIL Open Font License).',
            separatorIndent: 16,
            children: [
              FutureBuilder(
                future: PackageInfo.fromPlatform(),
                builder: (context, info) =>
                    ListRow(title: 'Version', value: info.data?.version ?? '', chevron: false),
              ),
            ],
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

  /// A row with a pop-up button: the value opens a menu, checking [current].
  Widget _picker<T>({
    required String title,
    required T current,
    required Map<T, String> options,
    required ValueChanged<T> onSelected,
  }) {
    return _PickerRow<T>(title: title, current: current, options: options, onSelected: onSelected);
  }
}

/// A Settings row whose trailing value is a pop-up button. The menu morphs out
/// of the value, and a tap anywhere on the row opens it too.
class _PickerRow<T> extends StatefulWidget {
  const _PickerRow({
    required this.title,
    required this.current,
    required this.options,
    required this.onSelected,
  });

  final String title;
  final T current;
  final Map<T, String> options;
  final ValueChanged<T> onSelected;

  @override
  State<_PickerRow<T>> createState() => _PickerRowState<T>();
}

class _PickerRowState<T> extends State<_PickerRow<T>> {
  VoidCallback? _open;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return ListRow(
      title: widget.title,
      chevron: false,
      onTap: () => _open?.call(),
      trailing: ActionMenu<T>(
        alignment: lg.GlassMenuAlignment.topRight,
        actions: [
          for (final entry in widget.options.entries)
            MenuAction(entry.key, entry.value, checked: entry.key == widget.current),
        ],
        onSelected: widget.onSelected,
        builder: (context, open) {
          _open = open;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: open,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.options[widget.current] ?? '',
                    style: NotesText.body.copyWith(color: colors.secondaryLabel),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    CupertinoIcons.chevron_up_chevron_down,
                    size: 14,
                    color: colors.tertiaryLabel,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
