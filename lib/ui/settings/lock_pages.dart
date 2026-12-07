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
    return SettingsPage('Note Lock', [
      FutureBuilder<bool>(
        future: _configured,
        builder: (_, state) {
          if (!state.hasData) return const Center(child: CupertinoActivityIndicator());
          return InsetGroup(
            separatorIndent: 16,
            footer: 'A forgotten password cannot be recovered.',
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
    ]);
  }
}

class AppLockSettings extends StatelessWidget {
  const AppLockSettings({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SettingsPage('App Lock', [
      StreamBuilder(
        stream: store.watchAppLock(),
        initialData: false,
        builder: (_, on) => InsetGroup(
          separatorIndent: 16,
          children: [
            ListRow(
              title: 'Require Unlock',
              chevron: false,
              trailing: CupertinoSwitch(
                value: on.requireData,
                activeTrackColor: NotesColors.of(context).accent,
                onChanged: (value) async {
                  if (value && !await deviceCanAuthenticate()) {
                    if (context.mounted) {
                      await showNotice(
                        context,
                        title: 'No Screen Lock',
                        message: 'Set a screen lock in your device settings.',
                      );
                    }
                    return;
                  }
                  if (value && !await authenticateDevice('Turn on App Lock')) return;
                  await store.setAppLock(value);
                },
              ),
            ),
            if (on.requireData)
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
          ],
        ),
      ),
    ]);
  }
}
