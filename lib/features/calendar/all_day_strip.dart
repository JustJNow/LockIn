import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/database.dart';
import '../../repositories/scheduled_block_repository.dart';
import '../../utils/local_date.dart';

/// All-day Google events for the selected day, in a strip above the grid.
///
/// They are kept off the timed grid on purpose: an all-day event mapped onto a
/// 24-hour column would blanket the whole day and make it undroppable. Here
/// they still warn you that the day is spoken for. Collapses to nothing when
/// there are none, so the grid loses no height on an ordinary day.
class AllDayStrip extends StatefulWidget {
  const AllDayStrip({super.key, required this.date});

  final DateTime date;

  @override
  State<AllDayStrip> createState() => _AllDayStripState();
}

class _AllDayStripState extends State<AllDayStrip> {
  late Stream<List<CalendarBlock>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = _watch();
  }

  @override
  void didUpdateWidget(covariant AllDayStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameDay(oldWidget.date, widget.date)) {
      setState(() => _stream = _watch());
    }
  }

  Stream<List<CalendarBlock>> _watch() => context
      .read<ScheduledBlockRepository>()
      .watchAllDayEvents(widget.date);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return StreamBuilder<List<CalendarBlock>>(
      stream: _stream,
      builder: (context, snapshot) {
        final events = snapshot.data ?? const <CalendarBlock>[];
        if (events.isEmpty) return const SizedBox.shrink();

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.4),
            border: Border(
              bottom: BorderSide(color: theme.dividerColor.withValues(alpha: 0.4)),
            ),
          ),
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final event in events) _AllDayChip(title: event.title),
            ],
          ),
        );
      },
    );
  }
}

class _AllDayChip extends StatelessWidget {
  const _AllDayChip({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    // Same muted, borderless treatment as a Google block on the grid, so it
    // reads as read-only at a glance.
    final brightness = Theme.of(context).brightness;
    final fill = brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    final textColor =
        brightness == Brightness.dark ? Colors.white70 : Colors.black54;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.event_outlined, size: 13, color: textColor),
          const SizedBox(width: 5),
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
