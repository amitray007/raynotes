import 'package:flutter/cupertino.dart';

import '../../l10n/strings.dart';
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
      return SettingsPage(context.l10n.sync, [Center(child: CupertinoActivityIndicator())]);
    }
    return SettingsPage(context.l10n.sync, [
      ValueListenableBuilder<SyncStatus>(
        valueListenable: scope.sync.status,
        builder: (context, status, _) => InsetGroup(
          footer: [
            _statusText(status),
            if (status.hasMissingBlobs) context.l10n.syncMissingBlobs,
            if (status.hasLocalCopies) context.l10n.anEditToANoteLockedOnMessage,
          ].join('\n'),
          separatorIndent: 16,
          children: [
            if (status.hasLockRecoveries)
              ListRow(
                title: context.l10n.recoverLockedNotes,
                onTap: () => recoverLockedNotes(context),
              ),
            ListRow(
              title: context.l10n.server,
              value: settings.endpoint.isEmpty
                  ? context.l10n.notSet
                  : Uri.tryParse(settings.endpoint)?.host,
              onTap: () => _editSetting(
                title: context.l10n.syncServer,
                message: context.l10n.enterYourWorkerUrlForExampleHttpsMessage,
                initial: settings.endpoint,
                placeholder: '',
                apply: (v) => SyncSettings(endpoint: v, token: settings.token),
              ),
            ),
            ListRow(
              title: context.l10n.token,
              value: settings.token.isEmpty ? context.l10n.notSet : '••••••',
              onTap: () => _editSetting(
                title: context.l10n.syncToken,
                message: context.l10n.useTheTokenFromYourWorker,
                initial: '',
                placeholder: context.l10n.token,
                secure: true,
                apply: (v) => SyncSettings(endpoint: settings.endpoint, token: v),
              ),
            ),
            ListRow(
              title: context.l10n.syncNow,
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
        : context
              .dateFormat('MMMd')
              .add_jm()
              .format(DateTime.fromMillisecondsSinceEpoch(status.lastSyncedAt!));
    return switch (status.phase) {
      SyncPhase.off => context.l10n.addAServerAndTokenToSync,
      SyncPhase.syncing => context.l10n.syncing,
      SyncPhase.failed => _syncError(status.error),
      SyncPhase.readOnly => context.l10n.syncReadOnlyNotice,
      SyncPhase.updateServer => context.l10n.syncUpdateServer,
      SyncPhase.updateClient => context.l10n.syncUpdateClient,
      SyncPhase.idle => last == null ? context.l10n.syncIsOn : context.l10n.lastSynced(last),
    };
  }

  String _syncError(String? error) {
    final strings = context.l10n;
    final code = RegExp(r'^Sync server error ([0-9]+)\.$').firstMatch(error ?? '')?.group(1);
    return switch (error) {
      'The sync server took too long to respond.' => strings.syncTimeout,
      'The sync token was rejected.' => strings.syncTokenRejected,
      'The sync server sent a reply Raynotes cannot read.' => strings.syncUnreadableReply,
      String text when text.startsWith('Could not reach the sync server:') =>
        strings.syncUnreachable,
      String text when text.startsWith('The server password is active again.') =>
        strings.syncPasswordRestored,
      _ when code != null => strings.syncHttpError(code),
      _ => strings.syncFailure,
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
