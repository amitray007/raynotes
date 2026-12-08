import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../app.dart';
import '../data/models.dart';
import '../data/preferences.dart';
import 'widgets/notes_page.dart';
import 'settings/appearance.dart';
import 'settings/backup_page.dart';
import 'settings/details.dart';
import 'settings/lock_pages.dart';
import 'settings/page.dart';
import 'settings/sync_page.dart';
import 'storage_screen.dart';
import 'folder_editor.dart';
import 'widgets/inset_group.dart';

const _sortLabels = {
  NoteSort.dateEdited: 'Date Edited',
  NoteSort.dateCreated: 'Date Created',
  NoteSort.title: 'Title',
};
const _blue = Color(0xff2488f8);
const _purple = Color(0xff8764dc);

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SettingsGroupSpacing(
      child: NotesPage(
        title: 'Settings',
        slivers: [
          SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                StreamBuilder(
                  stream: store.watchSort(),
                  initialData: NoteSort.dateEdited,
                  builder: (_, snap) => DestinationRow(
                    'Sort Notes By',
                    CupertinoIcons.sort_down,
                    _purple,
                    const _SortPage(),
                    value: _sortLabels[snap.data],
                  ),
                ),
                _preference(
                  'New Notes Start With',
                  CupertinoIcons.textformat,
                  const Color(0xffbd63d9),
                  store.watchNewNoteStyle,
                  NewNoteStyle.title,
                  {for (final v in NewNoteStyle.values) v: v.label},
                  store.setNewNoteStyle,
                ),
                _preference(
                  'Sort Checked Items',
                  CupertinoIcons.checkmark_square,
                  _blue,
                  store.watchCheckedSort,
                  CheckedSort.manual,
                  {for (final v in CheckedSort.values) v: v.label},
                  store.setCheckedSort,
                ),
                _preference(
                  'Auto Save',
                  CupertinoIcons.check_mark_circled_solid,
                  _blue,
                  store.watchAutoSave,
                  true,
                  const {true: 'On', false: 'Off'},
                  store.setAutoSave,
                  footer: 'Save while typing. With Auto Save off, edits are saved when you leave the note or the app.',
                ),
                _preference(
                  'Math Results',
                  CupertinoIcons.equal_circle_fill,
                  const Color(0xff6188e4),
                  store.watchDefaultMathResults,
                  MathResults.suggest,
                  {for (final value in MathResults.values) value: value.label},
                  store.setDefaultMathResults,
                  footer: 'Applies to new notes. Change the setting for a note in its More menu.',
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow(
                  'Sync',
                  CupertinoIcons.arrow_2_circlepath,
                  Color(0xff33b868),
                  SyncPage(),
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow('Backup', CupertinoIcons.cloud_upload_fill, _blue, BackupPage()),
                DestinationRow(
                  'Storage',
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
                if (!kIsWeb)
                  DestinationRow(
                    'App Lock',
                    CupertinoIcons.lock_shield_fill,
                    _blue,
                    AppLockSettings(),
                  ),
                ListRow(
                  title: 'Note Lock',
                  leading: const SettingsIcon(CupertinoIcons.lock_fill, _purple),
                  onTap: () => showFolderPage<void>(context, (_) => const NoteLockSettings()),
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow(
                  'Appearance',
                  CupertinoIcons.paintbrush_fill,
                  Color(0xffef8244),
                  AppearancePage(),
                ),
                DestinationRow(
                  'Language',
                  CupertinoIcons.globe,
                  _blue,
                  SettingsPage('Language', [
                    InsetGroup(
                      children: [
                        ListRow(
                          title: 'English',
                          chevron: false,
                          trailing: Icon(CupertinoIcons.check_mark),
                        ),
                      ],
                    ),
                  ]),
                  value: 'English',
                ),
              ],
            ),
          ),
          const SliverToBoxAdapter(child: HelpGroup()),
          const SliverToBoxAdapter(
            child: InsetGroup(
              children: [
                DestinationRow('About', CupertinoIcons.info, Color(0xff858591), AboutPage()),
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
        return SettingsPage('Sort Notes By', [
          ChoiceGroup(current: sort, options: _sortLabels, onChanged: store.setSort),
          StreamBuilder(
            stream: store.watchSortOrder(),
            initialData: SortDirection.natural,
            builder: (_, order) => ChoiceGroup(
              current: order.requireData,
              options: {for (final v in SortDirection.values) v: v.label(sort)},
              onChanged: store.setSortOrder,
            ),
          ),
        ]);
      },
    );
  }
}
