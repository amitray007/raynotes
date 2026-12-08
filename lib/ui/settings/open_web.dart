import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../note_actions.dart' show showToast;
import '../settings_screen.dart' deferred as settings;

Future<void> openSettings(BuildContext context) async {
  final source = ModalRoute.of(context);
  try {
    await settings.loadLibrary();
  } catch (_) {
    if (context.mounted && source?.isCurrent != false) {
      showToast(context, context.l10n.couldntOpenThisItem);
    }
    return;
  }
  if (!context.mounted || source?.isCurrent == false) return;
  await Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => settings.SettingsScreen()));
}
