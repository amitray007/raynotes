import 'package:flutter/cupertino.dart';
import 'package:intl/intl.dart';

import '../../app.dart';
import '../../sync/sync_engine.dart';
import '../../theme/tokens.dart';
import '../lock_ui.dart';
import '../widgets/dialogs.dart';
import '../widgets/inset_group.dart';
import 'page.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});
  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  SyncSettings? _settings;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_settings == null) {
      AppScope.of(context).sync.settings().then((value) {
        if (mounted) setState(() => _settings = value);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final settings = _settings;
    final colors = NotesColors.of(context);
    if (settings == null) {
      return const SettingsPage('Sync', [Center(child: CupertinoActivityIndicator())]);
    }
    return SettingsPage('Sync', [
      ValueListenableBuilder<SyncStatus>(
        valueListenable: scope.sync.status,
        builder: (context, status, _) => InsetGroup(
          footer: [
            _statusText(status),
            if (status.hasLocalCopies)
              'An edit to a note locked on another device was saved as a copy on this device.',
          ].join('\n'),
          separatorIndent: 16,
          children: [
            if (status.hasLockRecoveries)
              ListRow(title: 'Recover Locked Notes', onTap: () => recoverLockedNotes(context)),
            ListRow(
              title: 'Server',
              value: settings.endpoint.isEmpty ? 'Not Set' : Uri.tryParse(settings.endpoint)?.host,
              onTap: () => _editSetting(
                title: 'Sync Server',
                message: 'Enter your Worker URL, for example https://notes.example.workers.dev.',
                initial: settings.endpoint,
                placeholder: '',
                apply: (v) => SyncSettings(endpoint: v, token: settings.token),
              ),
            ),
            ListRow(
              title: 'Token',
              value: settings.token.isEmpty ? 'Not Set' : '••••••',
              onTap: () => _editSetting(
                title: 'Sync Token',
                message: 'Use the token from your Worker.',
                initial: '',
                placeholder: 'Token',
                secure: true,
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
    ]);
  }

  String _statusText(SyncStatus status) {
    final last = status.lastSyncedAt == null
        ? null
        : DateFormat('d MMM, HH:mm')
              .format(DateTime.fromMillisecondsSinceEpoch(status.lastSyncedAt!));
    return switch (status.phase) {
      SyncPhase.off => 'Add a server and token to sync.',
      SyncPhase.syncing => 'Syncing…',
      SyncPhase.failed => 'Sync failed: ${status.error}',
      SyncPhase.readOnly => status.notice!,
      SyncPhase.idle => last == null ? 'Sync is on.' : 'Last synced $last.',
    };
  }

  Future<void> _editSetting({
    required String title,
    required String message,
    required String initial,
    required String placeholder,
    required SyncSettings Function(String value) apply,
    bool secure = false,
  }) async {
    final sync = AppScope.of(context).sync;
    final value = await promptForText(
      context,
      title: title,
      message: message,
      initial: initial,
      placeholder: placeholder,
      secure: secure,
    );
    if (value == null) return;
    final next = apply(value.trim());
    await sync.saveSettings(next);
    if (mounted) setState(() => _settings = next);
  }
}
