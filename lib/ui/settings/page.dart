import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Scaffold;

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../widgets/glass.dart';
import '../widgets/inset_group.dart';

void openSettingsPage(BuildContext context, Widget page) =>
    Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => page));

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.title, this.children, {super.key});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return SettingsGroupSpacing(
      child: Scaffold(
        backgroundColor: colors.groupedBackground,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: NotesIcons.back(context),
                      label: context.l10n.back,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: NotesText.headline.copyWith(color: colors.label),
                      ),
                    ),
                    const SizedBox(width: 44),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  children: children,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DestinationRow extends StatelessWidget {
  const DestinationRow(this.title, this.icon, this.color, this.page, {this.value, super.key});
  final String title;
  final IconData icon;
  final Color color;
  final Widget page;
  final String? value;
  @override
  Widget build(BuildContext context) => ListRow(
    title: title,
    value: value,
    leading: SettingsIcon(icon, color),
    onTap: () => openSettingsPage(context, page),
  );
}

class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.icon, this.color, {super.key});
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
    child: Icon(icon, color: const Color(0xffffffff), size: 18),
  );
}

class ChoiceGroup<T> extends StatelessWidget {
  const ChoiceGroup({
    required this.current,
    required this.options,
    required this.onChanged,
    this.footer,
    this.leading,
    super.key,
  });
  final T current;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final Widget? Function(T)? leading;
  final String? footer;
  @override
  Widget build(BuildContext context) => InsetGroup(
    separatorIndent: 16,
    footer: footer,
    children: [
      for (final option in options.entries)
        Semantics(
          selected: current == option.key,
          child: ListRow(
            title: option.value,
            leading: leading?.call(option.key),
            chevron: false,
            trailing: current == option.key
                ? Icon(CupertinoIcons.check_mark, color: NotesColors.of(context).accent, size: 20)
                : null,
            onTap: () => onChanged(option.key),
          ),
        ),
    ],
  );
}

class SelectionPage<T> extends StatelessWidget {
  const SelectionPage(
    this.title,
    this.watch,
    this.initial,
    this.options,
    this.onChanged, {
    this.footer,
    super.key,
  });
  final String title;
  final Stream<T> Function() watch;
  final T initial;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final String? footer;
  @override
  Widget build(BuildContext context) => SettingsPage(title, [
    StreamBuilder<T>(
      stream: watch(),
      initialData: initial,
      builder: (_, snap) => ChoiceGroup(
        current: snap.requireData,
        options: options,
        onChanged: onChanged,
        footer: footer,
      ),
    ),
  ]);
}
