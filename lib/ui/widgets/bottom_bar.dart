import 'package:flutter/material.dart';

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
            label: 'Search',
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
                      Text('Search', style: NotesText.body.copyWith(color: colors.secondaryLabel)),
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
            label: 'New Note',
            size: NotesMetrics.barHeight,
            showEdge: true,
            onPressed: onCompose,
          ),
        ],
      ],
    );
  }
}
