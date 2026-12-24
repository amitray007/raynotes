import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/storage_health.dart';
import '../l10n/strings.dart';
import 'widgets/dialogs.dart';

/// Tells the user once about a damaged notes file, and once each time changes
/// stop reaching the disk.
class StorageNotices {
  StorageNotices(this._health, this._navigator) {
    _health.writesFailing.addListener(_report);
    if (_health.damaged) unawaited(_reportDamage());
    _report();
  }

  final StorageHealth _health;
  final NavigatorState? Function() _navigator;

  Future<void> _reportDamage() async {
    final context = _navigator()?.context;
    if (context == null) return;
    await showNotice(
      context,
      title: context.l10n.notesFileDamaged,
      message: context.l10n.notesFileDamagedMessage,
    );
    await _health.markSeen();
  }

  void _report() {
    final context = _navigator()?.context;
    if (context == null || !_health.writesFailing.value) return;
    showNotice(
      context,
      title: context.l10n.couldntSaveNote,
      message: context.l10n.storageFullMessage,
    );
  }
}
