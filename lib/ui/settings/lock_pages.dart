import 'package:flutter/cupertino.dart';

import '../../app.dart';
import '../../data/preferences.dart';
import '../../data/app_passcode.dart';
import '../../theme/tokens.dart';
import '../app_lock.dart';
import 'passcode_entry.dart';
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
                  Semantics(
                    container: true,
                    button: true,
                    child: ListRow(
                      title: 'Create Password',
                      chevron: false,
                      titleColor: colors.accent,
                      onTap: () async {
                        if (await ensureNotesPassword(context) && mounted) {
                          setState(() => _configured = Future.value(true));
                        }
                      },
                    ),
                  ),
                  StreamBuilder(
                    stream: scope.store.watchQuarantinedNotes(),
                    builder: (_, state) => state.data == true
                        ? ListRow(
                            title: 'Recover Locked Notes',
                            onTap: () => recoverLockedNotes(context),
                          )
                        : const SizedBox.shrink(),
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

enum _PasscodeStep { create, confirm, change, disable }

class AppLockSettings extends StatefulWidget {
  const AppLockSettings({
    super.key,
    this.checkDevice = deviceCanAuthenticate,
    this.authenticate = authenticateDevice,
  });
  final Future<bool> Function() checkDevice;
  final Future<bool> Function(String) authenticate;

  @override
  State<AppLockSettings> createState() => _AppLockSettingsState();
}

class _AppLockSettingsState extends State<AppLockSettings> {
  late final _deviceSupported = widget.checkDevice();
  _PasscodeStep? _step;
  AppLockCredential? _previous;
  String? _newPin;
  bool _busy = false;

  void _begin(_PasscodeStep step, AppLockCredential previous) {
    setState(() {
      _previous = previous;
      _newPin = null;
      _step = step;
    });
  }

  void _finish() {
    setState(() {
      _step = null;
      _newPin = null;
      _previous = null;
    });
  }

  Future<String?> _submit(String pin) async {
    final store = AppScope.of(context).store;
    final previous = _previous!;
    final step = _step;
    if (step == _PasscodeStep.create) {
      setState(() {
        _newPin = pin;
        _step = _PasscodeStep.confirm;
      });
      return null;
    }
    AppLockCredential next;
    if (step == _PasscodeStep.confirm) {
      if (pin != _newPin) return 'Passcodes don’t match.';
      next = AppLockCredential(await AppPasscode.hash(pin));
    } else {
      if (!await AppPasscode.verify(pin, previous.passcodeHash!)) return 'Incorrect passcode.';
      if (!mounted || _step != step || _previous != previous) return null;
      if (step == _PasscodeStep.change) {
        setState(() => _step = _PasscodeStep.create);
        return null;
      }
      next = AppLockCredential.off;
    }
    if (!mounted || _step != step || _previous != previous) return null;
    final changed = await store.replaceAppLock(previous, next);
    if (mounted) {
      _finish();
      if (!changed) showToast(context, 'App Lock changed. Try again.');
    }
    return null;
  }

  Future<void> _changeDevice(AppLockCredential previous) async {
    if (_busy) return;
    final store = AppScope.of(context).store;
    setState(() => _busy = true);
    try {
      final reason = previous.enabled ? 'Turn off App Lock' : 'Turn on App Lock';
      if (await widget.authenticate(reason) && mounted) {
        await store.replaceAppLock(
          previous,
          previous.enabled ? AppLockCredential.off : AppLockCredential.device,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final step = _step;
    if (step != null) {
      return FolderPage(
        title: 'App Lock',
        onBack: _finish,
        children: [
          PasscodeEntry(
            key: ValueKey(step),
            prompt: switch (step) {
              _PasscodeStep.create => 'Create a six-digit passcode',
              _PasscodeStep.confirm => 'Confirm your passcode',
              _ => 'Enter your current passcode',
            },
            onSubmit: _submit,
          ),
        ],
      );
    }
    return FolderPage(
      title: 'App Lock',
      children: [
        StreamBuilder(
          stream: store.watchAppLockCredential(),
          builder: (context, snap) {
            if (!snap.hasData) return const Center(child: CupertinoActivityIndicator());
            final credential = snap.requireData;
            return FutureBuilder(
              future: _deviceSupported,
              builder: (context, supported) {
                if (!supported.hasData) return const Center(child: CupertinoActivityIndicator());
                final useDevice = credential.enabled
                    ? credential.passcodeHash == null
                    : supported.requireData;
                return _controls(context, credential, useDevice);
              },
            );
          },
        ),
      ],
    );
  }

  Widget _controls(BuildContext context, AppLockCredential credential, bool useDevice) {
    final colors = NotesColors.of(context);
    final store = AppScope.of(context).store;
    return InsetGroup(
      separatorIndent: 16,
      children: [
        if (!credential.enabled) _introduction(colors, useDevice),
        if (credential.enabled)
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
        if (credential.enabled && !useDevice)
          ListRow(title: 'Change Passcode', onTap: () => _begin(_PasscodeStep.change, credential)),
        Semantics(
          container: true,
          button: true,
          child: ListRow(
            title: credential.enabled
                ? 'Turn Off App Lock'
                : useDevice
                ? 'Set Up App Lock'
                : 'Create Passcode',
            titleColor: colors.accent,
            chevron: false,
            onTap: _busy
                ? null
                : useDevice
                ? () => _changeDevice(credential)
                : () => _begin(
                    credential.enabled ? _PasscodeStep.disable : _PasscodeStep.create,
                    credential,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _introduction(NotesColors colors, bool useDevice) => Semantics(
    container: true,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: const Color(0xff2488f8),
              borderRadius: BorderRadius.circular(15),
            ),
            child: const Icon(CupertinoIcons.lock_shield_fill, size: 30, color: Color(0xffffffff)),
          ),
          const SizedBox(height: 12),
          Text(
            useDevice ? 'Protect the app' : 'Create a passcode for the app',
            style: NotesText.title3.copyWith(color: colors.label),
          ),
          const SizedBox(height: 6),
          Text(
            useDevice
                ? 'Use your device’s biometrics or screen lock.'
                : 'Choose six digits you’ll remember. You need this passcode to open Raynotes.',
            style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
          ),
        ],
      ),
    ),
  );
}
