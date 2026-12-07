import 'package:appflowy_editor/appflowy_editor.dart' show safeLaunchUrl;
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' show Theme, ThemeMode;
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lg;
import 'package:package_info_plus/package_info_plus.dart';

import '../app.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../data/preferences.dart';
import '../sync/sync_engine.dart';
import '../theme/tokens.dart';
import 'app_lock.dart';
import 'backup_actions.dart';
import 'lock_ui.dart';
import 'note_actions.dart' show showToast;
import 'widgets/action_menu.dart';
import 'widgets/dialogs.dart';
import 'widgets/inset_group.dart';
import 'storage_screen.dart';
import 'user_guide_screen.dart';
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
  bool _hasLockedNotes = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    scope.sync.settings().then((s) {
      if (mounted) setState(() => _settings = s);
    });
    scope.store.anyLockedNote().then((note) {
      if (mounted) setState(() => _hasLockedNotes = note != null);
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
        SliverToBoxAdapter(child: _appearanceGroup(scope, colors)),
        SliverToBoxAdapter(child: _notesGroup(scope)),
        SliverToBoxAdapter(child: _lockGroup(scope, colors)),
        if (!kIsWeb) SliverToBoxAdapter(child: _appLockGroup(scope, colors)),
        SliverToBoxAdapter(
          child: InsetGroup(
            header: const SectionHeader(title: 'Backup'),
            footer: 'A backup holds every note, folder, and photo in one .raynotes file. Locked notes stay locked.',
            separatorIndent: 16,
            children: [
              ListRow(title: 'Export Backup', onTap: () => exportBackup(context)),
              ListRow(title: 'Import Backup', onTap: () => importBackup(context)),
              ListRow(title: 'Storage', onTap: () => _open(const StorageScreen())),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: InsetGroup(
            header: const SectionHeader(title: 'Help'),
            separatorIndent: 16,
            children: [
              ListRow(title: 'User Guide', onTap: () => _open(const UserGuideScreen())),
              ListRow(
                title: 'Send Feedback',
                onTap: () => safeLaunchUrl('https://github.com/amitray007/raynotes/issues'),
              ),
            ],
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

  Widget _appearanceGroup(AppScope scope, NotesColors colors) {
    final store = scope.store;
    return StreamBuilder<GlassStylePref>(
      stream: store.watchGlassStyle(),
      builder: (context, styleSnap) => StreamBuilder<bool>(
        stream: store.watchReduceTransparency(),
        builder: (context, reduceSnap) => StreamBuilder<ThemeMode>(
          stream: store.watchThemeMode(),
          builder: (context, modeSnap) => StreamBuilder<AccentPreset>(
            stream: store.watchAccent(),
            builder: (context, accentSnap) => InsetGroup(
              header: const SectionHeader(title: 'Appearance'),
              separatorIndent: 16,
              children: [
                _picker<ThemeMode>(
                  title: 'Theme',
                  current: modeSnap.data ?? ThemeMode.system,
                  options: {for (final v in ThemeMode.values) v: v.label},
                  onSelected: store.setThemeMode,
                ),
                _AccentRow(
                  current: accentSnap.data ?? AccentPreset.yellow,
                  onSelected: store.setAccent,
                ),
                _picker<GlassStylePref>(
                  title: 'Style',
                  current: styleSnap.data ?? GlassStylePref.glass,
                  options: {for (final v in GlassStylePref.values) v: v.label},
                  onSelected: store.setGlassStyle,
                ),
                ListRow(
                  title: 'Reduce Transparency',
                  chevron: false,
                  trailing: CupertinoSwitch(
                    value: reduceSnap.data ?? false,
                    activeTrackColor: colors.accent,
                    onChanged: store.setReduceTransparency,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _notesGroup(AppScope scope) {
    final store = scope.store;
    return StreamBuilder<NoteSort>(
      stream: store.watchSort(),
      builder: (context, sortSnap) => StreamBuilder<SortDirection>(
        stream: store.watchSortOrder(),
        builder: (context, orderSnap) => StreamBuilder<CheckedSort>(
          stream: store.watchCheckedSort(),
          builder: (context, checkedSnap) => StreamBuilder<NewNoteStyle>(
            stream: store.watchNewNoteStyle(),
            builder: (context, styleSnap) {
              final sort = sortSnap.data ?? NoteSort.dateEdited;
              final order = orderSnap.data ?? SortDirection.natural;
              return InsetGroup(
                header: const SectionHeader(title: 'Notes'),
                separatorIndent: 16,
                children: [
                  _PickerRow<Object>(
                    title: 'Sort Notes By',
                    valueLabel: _sortLabels[sort]!,
                    actions: [
                      for (final entry in _sortLabels.entries)
                        MenuAction<Object>(entry.key, entry.value, checked: entry.key == sort),
                      for (final (index, value) in SortDirection.values.indexed)
                        MenuAction<Object>(
                          value,
                          value.label(sort),
                          checked: value == order,
                          dividerBefore: index == 0,
                        ),
                    ],
                    onSelected: (choice) => choice is NoteSort
                        ? store.setSort(choice)
                        : store.setSortOrder(choice as SortDirection),
                  ),
                  _picker<CheckedSort>(
                    title: 'Sort Checked Items',
                    current: checkedSnap.data ?? CheckedSort.manual,
                    options: {for (final v in CheckedSort.values) v: v.label},
                    onSelected: store.setCheckedSort,
                  ),
                  _picker<NewNoteStyle>(
                    title: 'New Notes Start With',
                    current: styleSnap.data ?? NewNoteStyle.title,
                    options: {for (final v in NewNoteStyle.values) v: v.label},
                    onSelected: store.setNewNoteStyle,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _lockGroup(AppScope scope, NotesColors colors) {
    return ListenableBuilder(
      listenable: scope.locker,
      builder: (context, _) {
        final rows = [
          if (_hasLockedNotes)
            ListRow(title: 'Change Password', onTap: () => _changePassword(context)),
          if (scope.locker.isUnlocked)
            ListRow(
              title: 'Lock Now',
              titleColor: colors.accent,
              chevron: false,
              onTap: scope.locker.lockAll,
            ),
        ];
        if (rows.isEmpty) return const SizedBox.shrink();
        return InsetGroup(
          header: const SectionHeader(title: 'Note Lock'),
          footer: 'Locked notes use one password on all your devices.',
          separatorIndent: 16,
          children: rows,
        );
      },
    );
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => screen));

  Widget _appLockGroup(AppScope scope, NotesColors colors) {
    final store = scope.store;
    return StreamBuilder<bool>(
      stream: store.watchAppLock(),
      builder: (context, onSnap) => StreamBuilder<AppLockDelay>(
        stream: store.watchAppLockDelay(),
        builder: (context, delaySnap) {
          final on = onSnap.data ?? false;
          return InsetGroup(
            header: const SectionHeader(title: 'App Lock'),
            footer: 'Ask for your fingerprint, face, or screen lock when Raynotes opens.',
            separatorIndent: 16,
            children: [
              ListRow(
                title: 'Require Unlock',
                chevron: false,
                trailing: CupertinoSwitch(
                  value: on,
                  activeTrackColor: colors.accent,
                  onChanged: (value) => _setAppLock(store, value),
                ),
              ),
              if (on)
                _picker<AppLockDelay>(
                  title: 'Lock After',
                  current: delaySnap.data ?? AppLockDelay.immediately,
                  options: {for (final v in AppLockDelay.values) v: v.label},
                  onSelected: store.setAppLockDelay,
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _setAppLock(NotesStore store, bool value) async {
    if (value) {
      if (!await deviceCanAuthenticate()) {
        if (mounted) {
          await showNotice(
            context,
            title: 'No Screen Lock',
            message: 'Set a fingerprint, PIN, or password in your device settings first.',
          );
        }
        return;
      }
      if (!await authenticateDevice('Turn on App Lock')) return;
    }
    await store.setAppLock(value);
  }

  Future<void> _changePassword(BuildContext context) async {
    if (await changeNotesPassword(context) && context.mounted) {
      showToast(context, 'Password Changed');
    }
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
    return _PickerRow<T>(
      title: title,
      valueLabel: options[current] ?? '',
      actions: [
        for (final entry in options.entries)
          MenuAction(entry.key, entry.value, checked: entry.key == current),
      ],
      onSelected: onSelected,
    );
  }
}

/// A Settings row whose trailing value is a pop-up button. The menu morphs out
/// of the value, and a tap anywhere on the row opens it too.
class _PickerRow<T> extends StatefulWidget {
  const _PickerRow({
    required this.title,
    required this.valueLabel,
    required this.actions,
    required this.onSelected,
  });

  final String title;
  final String valueLabel;
  final List<MenuAction<T>> actions;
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
        actions: widget.actions,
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
                    widget.valueLabel,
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

/// The row of accent color dots; a check marks the current one.
class _AccentRow extends StatelessWidget {
  const _AccentRow({required this.current, required this.onSelected});

  final AccentPreset current;
  final ValueChanged<AccentPreset> onSelected;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final preset in AccentPreset.values)
            Semantics(
              button: true,
              selected: preset == current,
              label: '${preset.label} accent color',
              child: GestureDetector(
                onTap: () => onSelected(preset),
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: preset.on(brightness), shape: BoxShape.circle),
                  child: preset == current
                      ? const Icon(CupertinoIcons.checkmark_alt, size: 18, color: Color(0xFFFFFFFF))
                      : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
