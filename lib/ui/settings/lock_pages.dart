import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../../l10n/strings.dart';
import '../../app.dart';
import '../../data/preferences.dart';
import '../../data/app_passcode.dart';
import '../../platform/app_passkey_stub.dart'
    if (dart.library.js_interop) '../../platform/app_passkey_web.dart';
import '../../theme/tokens.dart';
import '../app_lock.dart';
import 'passcode_entry.dart';
import '../widgets/inset_group.dart';
import '../lock_ui.dart';
import '../note_actions.dart' show showToast;
import 'page.dart';
import '../folder_editor.dart';

class NoteLockSettings extends StatefulWidget {
  const NoteLockSettings({super.key, this.closeAfterSetup = false});

  final bool closeAfterSetup;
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
      title: context.l10n.noteLock,
      children: [
        FutureBuilder<bool>(
          future: _configured,
          builder: (_, state) {
            if (!state.hasData) return const Center(child: CupertinoActivityIndicator());
            return InsetGroup(
              separatorIndent: 16,
              footer: state.requireData ? context.l10n.passwordWarningSettings : null,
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
                          context.l10n.createAPasswordToProtectYourNotes,
                          style: NotesText.title2.copyWith(color: colors.label),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          context.l10n.passwordWarningSettings,
                          style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
                        ),
                      ],
                    ),
                  ),
                  Semantics(
                    container: true,
                    button: true,
                    child: ListRow(
                      title: context.l10n.createPassword,
                      chevron: false,
                      titleColor: colors.accent,
                      onTap: () async {
                        if (await ensureNotesPassword(context) && mounted) {
                          if (widget.closeAfterSetup) {
                            Navigator.of(this.context).pop(true);
                          } else {
                            setState(() => _configured = Future.value(true));
                          }
                        }
                      },
                    ),
                  ),
                  StreamBuilder(
                    stream: scope.store.watchQuarantinedNotes(),
                    builder: (_, state) => state.data == true
                        ? ListRow(
                            title: context.l10n.recoverLockedNotes,
                            onTap: () => recoverLockedNotes(context),
                          )
                        : const SizedBox.shrink(),
                  ),
                ] else ...[
                  ListRow(
                    title: context.l10n.changePassword,
                    onTap: () async {
                      if (await changeNotesPassword(context) && context.mounted) {
                        showToast(context, context.l10n.passwordChanged);
                      }
                    },
                  ),
                  ListRow(
                    title: context.l10n.recoverLockedNotes,
                    onTap: () => recoverLockedNotes(context),
                  ),
                  ListenableBuilder(
                    listenable: scope.locker,
                    builder: (_, child) => ListRow(
                      title: context.l10n.lockNow,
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

enum _PasscodeStep { create, confirm, change, disable, addPasskey, createPasskey, removePasskey }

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
      if (pin != _newPin) return context.l10n.passcodesDontMatch;
      next = previous.withPasscodeHash(await AppPasscode.hash(pin));
    } else {
      final strings = context.l10n;
      if (!await AppPasscode.verify(pin, previous.passcodeHash!)) return strings.incorrectPasscode;
      if (!mounted || _step != step || _previous != previous) return null;
      if (step == _PasscodeStep.change) {
        setState(() => _step = _PasscodeStep.create);
        return null;
      }
      if (step == _PasscodeStep.addPasskey) {
        setState(() => _step = _PasscodeStep.createPasskey);
        return null;
      }
      next = step == _PasscodeStep.removePasskey
          ? AppLockCredential(previous.passcodeHash)
          : AppLockCredential.off;
    }
    if (!mounted || _step != step || _previous != previous) return null;
    final changed = await store.replaceAppLock(previous, next);
    if (mounted) {
      _finish();
      if (!changed) showToast(context, context.l10n.appLockChangedTryAgain);
    }
    return null;
  }

  Future<void> _changeDevice(AppLockCredential previous) async {
    if (_busy) return;
    final store = AppScope.of(context).store;
    setState(() => _busy = true);
    try {
      final reason = previous.enabled ? context.l10n.turnOffAppLock : context.l10n.turnOnAppLock;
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

  Future<void> _createPasskey(AppLockCredential previous) async {
    if (_busy) return;
    final store = AppScope.of(context).store;
    setState(() => _busy = true);
    try {
      final passkey = await createWebPasskey();
      if (!mounted || _step != _PasscodeStep.createPasskey || _previous != previous) return;
      if (passkey == null) {
        showToast(context, context.l10n.couldntCreatePasskey);
        return;
      }
      final changed = await store.replaceAppLock(
        previous,
        AppLockCredential.withPasskey(previous.passcodeHash!, passkey),
      );
      if (mounted && _previous == previous) {
        _finish();
        if (!changed) showToast(context, context.l10n.appLockChangedTryAgain);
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
        title: context.l10n.appLock,
        onBack: _finish,
        children: [
          if (step == _PasscodeStep.createPasskey)
            Center(
              child: CupertinoButton(
                onPressed: _busy ? null : () => _createPasskey(_previous!),
                child: _busy
                    ? const CupertinoActivityIndicator()
                    : Text(context.l10n.createPasskey),
              ),
            )
          else
            PasscodeEntry(
              key: ValueKey(step),
              prompt: switch (step) {
                _PasscodeStep.create => context.l10n.createASixDigitPasscode,
                _PasscodeStep.confirm => context.l10n.confirmYourPasscode,
                _ => context.l10n.enterYourCurrentPasscode,
              },
              onSubmit: _submit,
            ),
        ],
      );
    }
    return FolderPage(
      title: context.l10n.appLock,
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
                    : !kIsWeb && supported.requireData;
                return _controls(
                  context,
                  credential,
                  useDevice,
                  passkeyAvailable: kIsWeb && supported.requireData,
                );
              },
            );
          },
        ),
      ],
    );
  }

  Widget _controls(
    BuildContext context,
    AppLockCredential credential,
    bool useDevice, {
    required bool passkeyAvailable,
  }) {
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
              title: context.l10n.lockAfter,
              value: snap.requireData.localizedLabel(context.l10n),
              onTap: () => openSettingsPage(
                context,
                SelectionPage(context.l10n.lockAfter, store.watchAppLockDelay, snap.requireData, {
                  for (final v in AppLockDelay.values) v: v.localizedLabel(context.l10n),
                }, store.setAppLockDelay),
              ),
            ),
          ),
        if (credential.enabled && !useDevice)
          ListRow(
            title: context.l10n.changePasscode,
            onTap: () => _begin(_PasscodeStep.change, credential),
          ),
        if (kIsWeb && credential.passcodeHash != null)
          if (credential.passkey != null)
            ListRow(
              title: context.l10n.removePasskey,
              onTap: () => _begin(_PasscodeStep.removePasskey, credential),
            )
          else if (passkeyAvailable)
            ListRow(
              title: context.l10n.addPasskey,
              onTap: () => _begin(_PasscodeStep.addPasskey, credential),
            ),
        Semantics(
          container: true,
          button: true,
          child: ListRow(
            title: credential.enabled
                ? context.l10n.turnOffAppLockLabel
                : useDevice
                ? context.l10n.setUpAppLock
                : context.l10n.createPasscode,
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
            useDevice ? context.l10n.protectTheApp : context.l10n.createAPasscodeForTheApp,
            style: NotesText.title3.copyWith(color: colors.label),
          ),
          const SizedBox(height: 6),
          Text(
            useDevice
                ? context.l10n.useYourDevicesBiometricsOrScreenLock
                : context.l10n.chooseSixDigitsYoullRememberYouNeedMessage,
            style: NotesText.subheadline.copyWith(color: colors.secondaryLabel),
          ),
        ],
      ),
    ),
  );
}
