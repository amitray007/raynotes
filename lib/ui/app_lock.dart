import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Scaffold;
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../l10n/strings.dart';
import '../data/preferences.dart';
import '../data/app_passcode.dart';
import 'settings/passcode_entry.dart';
import '../data/store.dart';
import '../platform/app_passkey_stub.dart'
    if (dart.library.js_interop) '../platform/app_passkey_web.dart';
import '../theme/tokens.dart';

/// True when the app has been away long enough to ask again.
bool appLockExpired(AppLockDelay delay, Duration away) => away >= delay.duration;

/// Asks the device for biometrics or its screen lock. False on cancel or failure.
Future<bool> authenticateDevice(String reason, {AppPasskey? passkey}) async {
  if (kIsWeb) return passkey != null && await verifyWebPasskey(passkey);
  try {
    return await LocalAuthentication().authenticate(localizedReason: reason);
  } catch (_) {
    return false;
  }
}

/// Whether this device can check biometrics or a screen lock at all.
Future<bool> deviceCanAuthenticate() async {
  if (kIsWeb) return webPasskeyAvailable();
  try {
    return await LocalAuthentication().isDeviceSupported();
  } catch (_) {
    return false;
  }
}

/// Covers the app with [AppLockView] while App Lock is on and the app opened
/// fresh or came back after the chosen delay.
class AppLockGate extends StatefulWidget {
  const AppLockGate({
    super.key,
    required this.store,
    required this.child,
    this.wrapChild,
    this.initiallyEnabled,
  });

  final NotesStore store;
  final Widget child;
  final Widget Function(bool locked, Widget child)? wrapChild;
  final bool? initiallyEnabled;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  AppLockCredential? _method;
  AppLockDelay _delay = AppLockDelay.immediately;
  late bool _locked = widget.initiallyEnabled ?? true;
  static const _android = OptionalMethodChannel('raynotes/android');
  bool get _onAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool _asking = false;
  bool _passkeyFailed = false;
  Future<bool>? _passkeySupported;
  DateTime? _leftAt;
  int _session = 0;
  StreamSubscription<AppLockCredential>? _lockSetting;
  StreamSubscription<AppLockDelay>? _lockDelay;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _lockSetting = widget.store.watchAppLockCredential().listen((method) {
        final first = _method == null;
        if (!first && _method!.stored == method.stored) return;
        if (_onAndroid && (first || _method!.enabled != method.enabled)) {
          unawaited(_android.invokeMethod<void>('protectRecents', method.enabled));
        }
        setState(() {
          _method = method;
          _passkeyFailed = false;
          if (!method.enabled || first) _locked = method.enabled;
        });
        if (_locked && method.stored == true) unawaited(_unlockDevice());
      });
      _lockDelay = widget.store.watchAppLockDelay().listen((delay) => _delay = delay);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_lockSetting?.cancel());
    unawaited(_lockDelay?.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The device credential prompt itself can pause our Activity.
    if (_asking) return;
    // Android overview can take window focus without stopping the Activity.
    final focusLost = state == AppLifecycleState.inactive && _onAndroid;
    if (focusLost || state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      if (_leftAt != null) return;
      setState(() {
        _session++;
        _leftAt = DateTime.now();
      });
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      if (left == null) return;
      setState(() {
        _leftAt = null;
        if (_method?.enabled == true && appLockExpired(_delay, DateTime.now().difference(left))) {
          _locked = true;
          _passkeyFailed = false;
        }
      });
      if (_locked && _method?.stored == true) unawaited(_unlockDevice());
    }
  }

  Future<void> _unlockDevice() async {
    if (_asking || _leftAt != null) return;
    _asking = true;
    final ok = await authenticateDevice(context.l10n.unlockRaynotes);
    _asking = false;
    if (!mounted) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      setState(() => _leftAt ??= DateTime.now());
      return;
    }
    if (ok && _method?.stored == true && _leftAt == null) {
      setState(() => _locked = false);
    }
  }

  Future<String?> _unlockPasscode(String pin, String hash) async {
    final session = _session;
    final store = widget.store;
    final strings = context.l10n;
    if (!await AppPasscode.verify(pin, hash)) return strings.incorrectPasscode;
    final current = await store.appLockCredential();
    if (mounted && current.passcodeHash == hash && session == _session && _leftAt == null) {
      setState(() => _locked = false);
      if (AppPasscode.needsRehash(hash)) {
        final updated = await AppPasscode.hash(pin);
        await store.replaceAppLock(current, current.withPasscodeHash(updated));
      }
    }
    return null;
  }

  Future<void> _unlockPasskey(AppLockCredential credential, AppPasskey passkey) async {
    if (_asking || _leftAt != null || !_locked) return;
    final session = _session;
    setState(() {
      _asking = true;
      _passkeyFailed = false;
    });
    var ok = false;
    try {
      ok =
          await authenticateDevice(context.l10n.unlockRaynotes, passkey: passkey) &&
          (await widget.store.appLockCredential()).stored == credential.stored;
    } catch (_) {
      ok = false;
    } finally {
      if (mounted) {
        final state = WidgetsBinding.instance.lifecycleState;
        setState(() {
          _asking = false;
          if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
            _leftAt ??= DateTime.now();
            return;
          }
          if (session != _session || _method?.stored != credential.stored || _leftAt != null) {
            return;
          }
          if (ok) {
            _locked = false;
          } else {
            _passkeyFailed = true;
          }
        });
      }
    }
  }

  Widget _unlockControls(BuildContext context, String hash) {
    final credential = _method!;
    final passkey = kIsWeb ? credential.passkey : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        PasscodeEntry(
          prompt: context.l10n.enterYourPasscode,
          autofocus: passkey == null,
          onSubmit: (pin) => _unlockPasscode(pin, hash),
        ),
        if (passkey != null)
          FutureBuilder<bool>(
            future: _passkeySupported ??= deviceCanAuthenticate(),
            builder: (context, support) {
              if (support.data != true) return const SizedBox.shrink();
              return Column(
                children: [
                  CupertinoButton(
                    onPressed: _asking ? null : () => _unlockPasskey(credential, passkey),
                    child: _asking
                        ? const CupertinoActivityIndicator()
                        : Text(context.l10n.usePasskey),
                  ),
                  if (_passkeyFailed)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        context.l10n.couldntUnlockWithPasskey,
                        style: NotesText.footnote.copyWith(
                          color: NotesColors.of(context).destructive,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final hash = _method?.passcodeHash;
    final away = _leftAt != null && (_method?.enabled ?? widget.initiallyEnabled ?? true);
    final covered = away || _locked;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: covered,
          child: Offstage(
            offstage: covered,
            child: widget.wrapChild?.call(covered, widget.child) ?? widget.child,
          ),
        ),
        if (away)
          ColoredBox(color: NotesColors.of(context).groupedBackground)
        else if (_locked)
          Positioned.fill(
            child: hash == null
                ? AppLockView(onUnlock: _method?.stored == true ? _unlockDevice : null)
                : HeroControllerScope.none(
                    key: ValueKey(_method?.stored),
                    child: Navigator(
                      onGenerateRoute: (_) => CupertinoPageRoute<void>(
                        builder: (_) {
                          final colors = NotesColors.of(context);
                          return Scaffold(
                            backgroundColor: colors.groupedBackground,
                            body: SafeArea(
                              child: Center(
                                child: SingleChildScrollView(child: _unlockControls(context, hash)),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
      ],
    );
  }
}

/// The full-screen cover: the app icon and an Unlock button.
class AppLockView extends StatelessWidget {
  const AppLockView({super.key, required this.onUnlock});

  final VoidCallback? onUnlock;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return ColoredBox(
      color: colors.groupedBackground,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Image.asset('assets/icon.png', width: 96, height: 96),
            ),
            const SizedBox(height: 20),
            Text(
              context.l10n.raynotesIsLocked,
              style: NotesText.title3.copyWith(color: colors.label),
            ),
            const SizedBox(height: 24),
            CupertinoButton.filled(
              color: colors.accent,
              borderRadius: BorderRadius.circular(22),
              onPressed: onUnlock,
              child: Text(context.l10n.unlock, style: TextStyle(color: Color(0xFF000000))),
            ),
          ],
        ),
      ),
    );
  }
}
