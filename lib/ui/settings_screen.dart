import 'package:flutter/cupertino.dart';

import '../l10n/strings.dart';
import '../app.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import 'widgets/notes_page.dart';
import 'settings/appearance.dart';
import 'settings/backup_page.dart';
import 'settings/details.dart';
import 'settings/lock_pages.dart';
import 'settings/page.dart';
import 'settings/math_page.dart';
import 'settings/sync_page.dart';
import 'storage_screen.dart';
import 'folder_editor.dart';
import 'widgets/inset_group.dart';

const _blue = Color(0xff2488f8);
const _purple = Color(0xff8764dc);

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SettingsGroupSpacing(
      child: NotesPage(
        title: context.l10n.settings,
        slivers: [
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                StreamBuilder(
                  stream: store.watchSort(),
                  initialData: NoteSort.dateEdited,
                  builder: (_, snap) => DestinationRow(
                    context.l10n.sortNotesBy,
                    CupertinoIcons.sort_down,
                    _purple,
                    const _SortPage(),
                    value: snap.requireData.localizedLabel(context.l10n),
                  ),
                ),
                _preference(
                  context.l10n.newNotesStartWith,
                  CupertinoIcons.textformat,
                  const Color(0xffbd63d9),
                  store.watchNewNoteStyle,
                  NewNoteStyle.title,
                  {for (final v in NewNoteStyle.values) v: v.localizedLabel(context.l10n)},
                  store.setNewNoteStyle,
                ),
                _preference(
                  context.l10n.sortCheckedItems,
                  CupertinoIcons.checkmark_square,
                  _blue,
                  store.watchCheckedSort,
                  CheckedSort.manual,
                  {for (final v in CheckedSort.values) v: v.localizedLabel(context.l10n)},
                  store.setCheckedSort,
                ),
                _preference(
                  context.l10n.autoSave,
                  CupertinoIcons.check_mark_circled_solid,
                  _blue,
                  store.watchAutoSave,
                  true,
                  {true: context.l10n.onLabel, false: context.l10n.off},
                  store.setAutoSave,
                  footer: context.l10n.saveNotesAsYouType,
                ),
                StreamBuilder(
                  stream: store.watchDefaultMathResults(),
                  initialData: MathResults.suggest,
                  builder: (_, snap) => DestinationRow(
                    context.l10n.mathResults,
                    CupertinoIcons.equal_circle_fill,
                    const Color(0xff6188e4),
                    const MathResultsPage(),
                    value: snap.requireData.localizedLabel(context.l10n),
                  ),
                ),
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow(
                  context.l10n.sync,
                  CupertinoIcons.arrow_2_circlepath,
                  Color(0xff33b868),
                  SyncPage(),
                ),
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow(
                  context.l10n.backup,
                  CupertinoIcons.cloud_upload_fill,
                  _blue,
                  BackupPage(),
                ),
                DestinationRow(
                  context.l10n.storage,
                  CupertinoIcons.tray_full_fill,
                  Color(0xff48b8d7),
                  StorageScreen(),
                ),
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                ListRow(
                  title: context.l10n.appLock,
                  leading: const SettingsIcon(CupertinoIcons.lock_shield_fill, _blue),
                  onTap: () => showFolderPage<void>(context, (_) => const AppLockSettings()),
                ),
                ListRow(
                  title: context.l10n.noteLock,
                  leading: const SettingsIcon(CupertinoIcons.lock_fill, _purple),
                  onTap: () => showFolderPage<void>(context, (_) => const NoteLockSettings()),
                ),
              ],
            ),
          ),
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow(
                  context.l10n.appearance,
                  CupertinoIcons.paintbrush_fill,
                  Color(0xffef8244),
                  AppearancePage(),
                ),
                StreamBuilder(
                  stream: store.watchLanguageName(),
                  initialData: AppLanguage.english.name,
                  builder: (context, snap) => DestinationRow(
                    context.l10n.language,
                    CupertinoIcons.globe,
                    _blue,
                    _LanguagePage(snap.requireData),
                    value: snap.requireData.languageName(context.l10n),
                  ),
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(child: HelpGroup()),
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow(
                  context.l10n.about,
                  CupertinoIcons.info,
                  Color(0xff858591),
                  AboutPage(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _preference<T>(
    String title,
    IconData icon,
    Color color,
    Stream<T> Function() watch,
    T initial,
    Map<T, String> options,
    ValueChanged<T> set, {
    String? footer,
  }) => StreamBuilder<T>(
    stream: watch(),
    initialData: initial,
    builder: (_, snap) => DestinationRow(
      title,
      icon,
      color,
      SelectionPage(title, watch, snap.requireData, options, set, footer: footer),
      value: options[snap.data],
    ),
  );
}

class _SortPage extends StatelessWidget {
  const _SortPage();
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return StreamBuilder(
      stream: store.watchSort(),
      initialData: NoteSort.dateEdited,
      builder: (_, snap) {
        final sort = snap.requireData;
        return SettingsPage(context.l10n.sortNotesBy, [
          ChoiceGroup(
            current: sort,
            options: {for (final sort in NoteSort.values) sort: sort.localizedLabel(context.l10n)},
            onChanged: store.setSort,
          ),
          StreamBuilder(
            stream: store.watchSortOrder(),
            initialData: SortDirection.natural,
            builder: (_, order) => ChoiceGroup(
              current: order.requireData,
              options: {
                for (final v in SortDirection.values) v: v.localizedLabel(context.l10n, sort),
              },
              onChanged: store.setSortOrder,
            ),
          ),
        ]);
      },
    );
  }
}

const _languageFlags = {
  'indonesian': '🇮🇩',
  'malay': '🇲🇾',
  'german': '🇩🇪',
  'english': '🇺🇸',
  'spanish': '🇪🇸',
  'filipino': '🇵🇭',
  'french': '🇫🇷',
  'italian': '🇮🇹',
  'brazilianPortuguese': '🇧🇷',
  'finnish': '🇫🇮',
  'vietnamese': '🇻🇳',
  'turkish': '🇹🇷',
  'russian': '🇷🇺',
  'ukrainian': '🇺🇦',
  'arabic': '🇸🇦',
  thaiLanguage: '🇹🇭',
};

class _LanguagePage extends StatelessWidget {
  const _LanguagePage(this.initial);
  final String initial;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final strings = context.l10n;
    return SettingsPage(strings.language, [
      StreamBuilder(
        stream: store.watchLanguageName(),
        initialData: initial,
        builder: (_, snapshot) => ChoiceGroup(
          current: snapshot.requireData,
          options: {
            for (final name in [AppLanguage.system.name, ..._languageFlags.keys])
              name: name.languageName(strings),
          },
          onChanged: store.setLanguageName,
          leading: (name) {
            final flag = _languageFlags[name];
            if (flag == null) return null;
            return ExcludeSemantics(child: Text(flag, style: const TextStyle(fontSize: 19)));
          },
        ),
      ),
    ]);
  }
}
