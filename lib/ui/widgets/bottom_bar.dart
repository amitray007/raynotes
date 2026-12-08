import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import 'glass.dart';

/// The iOS 26/27 floating bottom bar: a 48 point glass search capsule and a
/// separate round glass compose button.
class SearchComposeBar extends StatelessWidget {
  const SearchComposeBar({super.key, required this.onSearch, this.onCompose});

  final VoidCallback onSearch;
  final VoidCallback? onCompose;

  @override
  Widget build(BuildContext context) {
    final colors = NotesColors.of(context);
    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: context.l10n.search,
            container: true,
            excludeSemantics: true,
            onTap: onSearch,
            child: PressScale(
              onPressed: onSearch,
              child: SizedBox(
                height: NotesMetrics.barHeight,
                child: GlassSurface(
                  showEdge: true,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Icon(NotesIcons.search, size: 20, color: colors.secondaryLabel),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          context.l10n.search,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: NotesText.body.copyWith(color: colors.secondaryLabel),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (onCompose != null) ...[
          const SizedBox(width: 12),
          GlassIconButton(
            icon: NotesIcons.compose,
            label: context.l10n.newNote,
            size: NotesMetrics.barHeight,
            showEdge: true,
            onPressed: onCompose,
          ),
        ],
      ],
    );
  }
}
