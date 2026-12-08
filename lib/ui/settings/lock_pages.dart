import 'package:flutter/cupertino.dart';

import '../../app.dart';
import '../../data/preferences.dart';
import '../../theme/tokens.dart';
import '../app_lock.dart';
import '../widgets/dialogs.dart';
import '../widgets/inset_group.dart';
import '../lock_ui.dart';
import '../note_actions.dart' show showToast;
import 'page.dart';
import '../folder_editor.dart';

class NoteLockSettings extends StatefulWidget {
  const NoteLockSettings({super.key});
  @override
  State<NoteLockSettings> createState() => _NoteLockSettingsState();
}

class _NoteLockSettingsState extends State<NoteLockSettings> {
  late Future<bool> _configured;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = AppScope.of(context);
    _configured = scope.locker.passwordCheck(scope.store).then((value) => value != null);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final colors = NotesColors.of(context);
    return FolderPage(
      title: 'Note Lock',
      children: [
        FutureBuilder<bool>(
          future: _configured,
          builder: (_, state) {
            if (!state.hasData) return const Center(child: CupertinoActivityIndicator());
            return InsetGroup(
              separatorIndent: 16,
              footer: 'If you forget your password, you’ll lose access to locked notes.',
              children: [
                if (!state.requireData) ...[
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xff6667de),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            CupertinoIcons.lock_fill,
                            color: Color(0xffffffff),
                            size: 24,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Create a password to protect your notes',
                          style: NotesText.title2.copyWith(color: colors.label),
                        ),
                      ],
                    ),
                  ),
                  ListRow(
                    title: 'Create Password',
                    chevron: false,
                    titleColor: colors.accent,
                    onTap: () async {
                      if (await ensureNotesPassword(context) && mounted) {
                        setState(() => _configured = Future.value(true));
                      }
                    },
                  ),
                ] else ...[
                  ListRow(
                    title: 'Change Password',
                    onTap: () async {
                      if (await changeNotesPassword(context) && context.mounted) {
                        showToast(context, 'Password Changed');
                      }
                    },
                  ),
                  ListRow(title: 'Recover Locked Notes', onTap: () => recoverLockedNotes(context)),
                  ListenableBuilder(
                    listenable: scope.locker,
                    builder: (_, child) => ListRow(
                      title: 'Lock Now',
                      chevron: false,
                      titleColor: scope.locker.isUnlocked ? colors.accent : colors.tertiaryLabel,
                      onTap: scope.locker.isUnlocked ? scope.locker.lockAll : null,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class AppLockSettings extends StatefulWidget {
  const AppLockSettings({super.key});

  @override
  State<AppLockSettings> createState() => _AppLockSettingsState();
}

class _AppLockSettingsState extends State<AppLockSettings> {
  bool _changing = false;

  Future<void> _change(bool enable) async {
    final store = AppScope.of(context).store;
    setState(() => _changing = true);
    try {
      if (enable && !await deviceCanAuthenticate()) {
        if (mounted) {
          await showNotice(
            context,
            title: 'Set a Screen Lock',
            message: 'Open your device settings and set a screen lock to use App Lock.',
          );
        }
        return;
      }
      if (enable && !await authenticateDevice('Turn on App Lock')) return;
      await store.setAppLock(enable);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final colors = NotesColors.of(context);
    return SettingsPage('App Lock', [
      StreamBuilder(
        stream: store.watchAppLock(),
        builder: (_, snap) {
          if (!snap.hasData) return const Center(child: CupertinoActivityIndicator());
          final enabled = snap.requireData;
          return InsetGroup(
            separatorIndent: 16,
            footer: 'App Lock uses your device’s biometrics or screen lock.',
            children: [
              ListRow(
                title: 'App Lock',
                value: enabled ? 'On' : 'Off',
                leading: const SettingsIcon(CupertinoIcons.lock_shield_fill, Color(0xff2488f8)),
                chevron: false,
              ),
              if (enabled)
                StreamBuilder(
                  stream: store.watchAppLockDelay(),
                  initialData: AppLockDelay.immediately,
                  builder: (_, snap) => ListRow(
                    title: 'Lock After',
                    value: snap.requireData.label,
                    onTap: () => openSettingsPage(
                      context,
                      SelectionPage('Lock After', store.watchAppLockDelay, snap.requireData, {
                        for (final v in AppLockDelay.values) v: v.label,
                      }, store.setAppLockDelay),
                    ),
                  ),
                ),
              ListRow(
                title: enabled ? 'Turn Off App Lock' : 'Set Up App Lock',
                titleColor: _changing ? colors.secondaryLabel : colors.accent,
                chevron: false,
                trailing: _changing ? const CupertinoActivityIndicator() : null,
                onTap: _changing ? null : () => _change(!enabled),
              ),
            ],
          );
        },
      ),
    ]);
  }
}
