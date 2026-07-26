import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../theme/palette.dart';

/// Renders one calendar block per the three treatments in CLAUDE.md's
/// calendar spec — categorised local, unassigned local, read-only Google —
/// which must stay visually distinguishable from one another.
class ScheduledBlockWidget extends StatelessWidget {
  const ScheduledBlockWidget({super.key, required this.block});

  final CalendarBlock block;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isGoogle = block.source == BlockSource.google;

    final Color fill;
    Border? border;
    Color textColor;
    if (isGoogle) {
      fill = brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.06);
      textColor =
          brightness == Brightness.dark ? Colors.white70 : Colors.black54;
    } else {
      final tone = paletteTone(block.paletteKey, brightness);
      fill = tone.fill;
      border = Border.all(color: tone.accent, width: 1.5);
      textColor = brightness == Brightness.dark ? Colors.white : Colors.black87;
    }

    return Container(
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: fill,
        border: border,
        borderRadius: BorderRadius.circular(6),
      ),
      clipBehavior: Clip.antiAlias,
      child: Text(
        block.title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: textColor,
          decoration: block.isDone ? TextDecoration.lineThrough : null,
        ),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
