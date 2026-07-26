import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../cubit/todos_cubit.dart';
import '../../data/database.dart';
import '../../repositories/habit_repository.dart';
import '../../repositories/scheduled_block_repository.dart';
import '../../utils/local_date.dart';
import 'drag_payload.dart';

/// Collapsible tray of unscheduled items, always on the Calendar screen
/// (never Home) so a drag can survive nothing — a drag gesture cannot
/// survive a tab switch. Also a `DragTarget` in its own right: dropping a
/// scheduled block here unschedules it.
class Tray extends StatefulWidget {
  const Tray({super.key, required this.date});

  final DateTime date;

  @override
  State<Tray> createState() => _TrayState();
}

class _TrayState extends State<Tray> {
  bool _expanded = true;
  late Stream<List<HabitOccurrenceEntry>> _habitStream;

  @override
  void initState() {
    super.initState();
    _habitStream = context
        .read<HabitRepository>()
        .watchUnscheduledOccurrences(formatLocalDate(widget.date));
  }

  @override
  void didUpdateWidget(covariant Tray oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameDay(oldWidget.date, widget.date)) {
      setState(() {
        _habitStream = context
            .read<HabitRepository>()
            .watchUnscheduledOccurrences(formatLocalDate(widget.date));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<DragPayload>(
      onWillAcceptWithDetails: (details) =>
          details.data is RescheduleBlockPayload,
      onAcceptWithDetails: (details) {
        final payload = details.data;
        if (payload is RescheduleBlockPayload) {
          context.read<ScheduledBlockRepository>().unschedule(payload.blockId);
        }
      },
      builder: (context, candidateData, rejectedData) {
        final highlighted = candidateData.isNotEmpty;
        return Container(
          decoration: BoxDecoration(
            color: highlighted
                ? Theme.of(context).colorScheme.primaryContainer
                : Theme.of(context).colorScheme.surface,
            border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    child: Row(
                      children: [
                        const Text('Unscheduled',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        const Spacer(),
                        Icon(_expanded ? Icons.expand_more : Icons.expand_less),
                      ],
                    ),
                  ),
                ),
                if (_expanded) _buildContent(context),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 88, maxHeight: 120),
      child: BlocBuilder<TodosCubit, List<Todo>>(
        builder: (context, todos) {
          return StreamBuilder<List<HabitOccurrenceEntry>>(
            stream: _habitStream,
            builder: (context, snapshot) {
              final habitEntries = snapshot.data ?? const [];
              if (todos.isEmpty && habitEntries.isEmpty) {
                return const Center(
                  child: Text(
                    'Nothing unscheduled.',
                    style: TextStyle(color: Colors.grey),
                  ),
                );
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Row(
                  children: [
                    for (final todo in todos)
                      _TrayChip(
                        payload: NewTodoPayload(
                          todoId: todo.id,
                          title: todo.title,
                          durationMinutes: todo.durationMinutes,
                        ),
                      ),
                    for (final entry in habitEntries)
                      _TrayChip(
                        payload: NewHabitOccurrencePayload(
                          occurrenceId: entry.occurrence.id,
                          title: entry.habit.title,
                          durationMinutes: entry.habit.durationMinutes,
                        ),
                        icon: Icons.repeat,
                      ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _TrayChip extends StatelessWidget {
  const _TrayChip({required this.payload, this.icon});

  final DragPayload payload;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      width: 132,
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Theme.of(context).colorScheme.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  payload.title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Text('${payload.durationMinutes} min',
              style: const TextStyle(fontSize: 12)),
        ],
      ),
    );

    // Plain Draggable, not LongPressDraggable: tray chips have no competing
    // tap gesture, so a drag can start immediately without a hold delay.
    return Draggable<DragPayload>(
      data: payload,
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(width: 132, child: chip),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: chip),
      child: chip,
    );
  }
}
