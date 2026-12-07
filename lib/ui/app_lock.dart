import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

import '../data/preferences.dart';
import '../data/store.dart';
import '../theme/tokens.dart';

/// True when the app has been away long enough to ask again.
bool appLockExpired(AppLockDelay delay, Duration away) => away >= delay.duration;

/// Asks the device for biometrics or its screen lock. False on cancel or failure.
Future<bool> authenticateDevice(String reason) async {
  try {
    return await LocalAuthentication().authenticate(localizedReason: reason);
  } catch (_) {
    return false;
  }
}

/// Whether this device can check biometrics or a screen lock at all.
Future<bool> deviceCanAuthenticate() async {
  try {
    return await LocalAuthentication().isDeviceSupported();
  } catch (_) {
    return false;
  }
}

/// Covers the app with [AppLockView] while App Lock is on and the app opened
/// fresh or came back after the chosen delay. Does nothing on the web.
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
  late bool _enabled = widget.initiallyEnabled ?? false;
  AppLockDelay _delay = AppLockDelay.immediately;
  // Starts locked until the preference is read, so notes never flash.
  late bool _locked = !kIsWeb && (widget.initiallyEnabled ?? true);
  bool _asking = false;
  DateTime? _leftAt;
  StreamSubscription<bool>? _lockSetting;
  StreamSubscription<AppLockDelay>? _lockDelay;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) return;
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _lockSetting = widget.store.watchAppLock().listen((on) {
        if (on == _enabled && (on || !_locked)) return;
        setState(() {
          _enabled = on;
          if (!on) _locked = false;
        });
      });
      _lockDelay = widget.store.watchAppLockDelay().listen((delay) => _delay = delay);
      if (widget.initiallyEnabled == null) {
        unawaited(_readInitialLock());
      } else if (_locked) {
        unawaited(_unlock());
      }
    });
  }

  Future<void> _readInitialLock() async {
    final on = await widget.store.appLock();
    if (!mounted) return;
    setState(() {
      _enabled = on;
      _locked = on;
    });
    if (on) await _unlock();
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
    if (!_enabled || _asking) return;
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      _leftAt = null;
      if (left != null && appLockExpired(_delay, DateTime.now().difference(left))) {
        setState(() => _locked = true);
        _unlock();
      }
    }
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    final ok = await authenticateDevice('Unlock Raynotes');
    _asking = false;
    _leftAt = null;
    if (ok && mounted) setState(() => _locked = false);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.wrapChild?.call(_locked, widget.child) ?? widget.child,
        if (_locked) Positioned.fill(child: AppLockView(onUnlock: _unlock)),
      ],
    );
  }
}

/// The full-screen cover: the app icon and an Unlock button.
class AppLockView extends StatelessWidget {
  const AppLockView({super.key, required this.onUnlock});

  final VoidCallback onUnlock;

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
            Text('Raynotes is Locked', style: NotesText.title3.copyWith(color: colors.label)),
            const SizedBox(height: 24),
            CupertinoButton.filled(
              color: colors.accent,
              borderRadius: BorderRadius.circular(22),
              onPressed: onUnlock,
              child: const Text('Unlock', style: TextStyle(color: Color(0xFF000000))),
            ),
          ],
        ),
      ),
    );
  }
}
