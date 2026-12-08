import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../data/models.dart';
import '../../theme/tokens.dart';
import 'glass.dart';

final folderIcons = <String, ({String Function(AppLocalizations) label, IconData icon})>{
  'folder': (label: (s) => s.folder, icon: NotesIcons.folder),
  'star': (label: (s) => s.star, icon: CupertinoIcons.star),
  'heart': (label: (s) => s.heart, icon: CupertinoIcons.heart),
  'bolt': (label: (s) => s.bolt, icon: CupertinoIcons.bolt),
  'bookmark': (label: (s) => s.bookmark, icon: CupertinoIcons.bookmark),
  'briefcase': (label: (s) => s.briefcase, icon: CupertinoIcons.briefcase),
  'book': (label: (s) => s.book, icon: CupertinoIcons.book),
  'pencil': (label: (s) => s.pencil, icon: CupertinoIcons.pencil),
  'camera': (label: (s) => s.camera, icon: CupertinoIcons.camera),
  'music_note': (label: (s) => s.music, icon: CupertinoIcons.music_note),
  'bag': (label: (s) => s.shopping, icon: CupertinoIcons.bag),
  'gift': (label: (s) => s.gift, icon: CupertinoIcons.gift),
  'house': (label: (s) => s.home, icon: CupertinoIcons.house),
  'airplane': (label: (s) => s.airplane, icon: CupertinoIcons.airplane),
  'globe': (label: (s) => s.globe, icon: CupertinoIcons.globe),
  'leaf': (label: (s) => s.leaf, icon: CupertinoIcons.leaf_arrow_circlepath),
  'sun_max': (label: (s) => s.sun, icon: CupertinoIcons.sun_max),
  'moon': (label: (s) => s.moon, icon: CupertinoIcons.moon),
  'lightbulb': (label: (s) => s.lightBulb, icon: CupertinoIcons.lightbulb),
  'calendar': (label: (s) => s.calendar, icon: CupertinoIcons.calendar),
  'clock': (label: (s) => s.clock, icon: CupertinoIcons.clock),
  'flag': (label: (s) => s.flag, icon: CupertinoIcons.flag),
  'game_controller': (label: (s) => s.gameController, icon: CupertinoIcons.game_controller),
  'paintbrush': (label: (s) => s.paintbrush, icon: CupertinoIcons.paintbrush),
};

Color folderTint(BuildContext context, FolderColor? color) => switch (color) {
  FolderColor.yellow => const Color(0xFFDBA309),
  FolderColor.orange => const Color(0xFFF08717),
  FolderColor.red => const Color(0xFFF1434C),
  FolderColor.pink => const Color(0xFFE94280),
  FolderColor.purple => const Color(0xFFAA56DB),
  FolderColor.indigo => const Color(0xFF625CDB),
  FolderColor.blue => const Color(0xFF2580EA),
  FolderColor.cyan => const Color(0xFF179CB9),
  null => NotesColors.of(context).accent,
};

/// One appearance for folder rows, previews and destination sheets.
class FolderGlyph extends StatelessWidget {
  const FolderGlyph({super.key, required this.appearance, this.size = 28, this.defaultTint});

  final FolderAppearance appearance;
  final double size;
  final Color? defaultTint;

  @override
  Widget build(BuildContext context) {
    final tint = appearance.color == null
        ? defaultTint ?? NotesColors.of(context).accent
        : folderTint(context, appearance.color);
    final emoji = appearance.emoji;
    final foreground = appearance.background ? Colors.white : tint;
    final glyphSize = size * (appearance.background ? 0.63 : 0.86);
    final Widget glyph = emoji != null && emoji.isNotEmpty
        ? FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(emoji, maxLines: 1, style: TextStyle(fontSize: glyphSize, height: 1.2)),
          )
        : Icon(
            folderIcons[appearance.icon]?.icon ?? NotesIcons.folder,
            size: glyphSize,
            color: foreground,
          );
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(size * 0.3)),
          gradient: appearance.background
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(tint, Colors.white, 0.15)!,
                    Color.lerp(tint, Colors.black, 0.13)!,
                  ],
                )
              : null,
        ),
        child: Center(child: glyph),
      ),
    );
  }
}

double folderIndent(int depth) => depth.clamp(0, 4) * 16.0;
