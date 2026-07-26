import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/database.dart';
import '../../repositories/scheduled_block_repository.dart';
import '../../utils/local_date.dart';
import 'block_widget.dart';
import 'drag_payload.dart';
import 'overlap_layout.dart';

/// Pixels per minute — 30-minute rows render at 30 * this many pixels tall.
const double pixelsPerMinute = 1.4;
const double dayHeightPx = 24 * 60 * pixelsPerMinute;
const double _timeGutterWidth = 56;
const double _autoScrollEdge = 60;
const double _autoScrollStep = 14;

/// The scrollable single-day grid: time gutter + a `Stack` of `Positioned`
/// blocks driven by [ScheduledBlockRepository.watchDay], wrapped in the
/// single `DragTarget` that accepts drops from the tray or from rescheduling
/// an existing block. Per CLAUDE.md: one `DragTarget` for the whole grid,
/// not one per time slot.
class DayGrid extends StatefulWidget {
  const DayGrid({super.key, required this.date});

  final DateTime date;

  @override
  State<DayGrid> createState() => _DayGridState();
}

class _DayGridState extends State<DayGrid> {
  final _gridKey = GlobalKey();
  final _scrollController = ScrollController();
  Timer? _autoScrollTimer;
  late Stream<List<CalendarBlock>> _stream;

  @override
  void initState() {
    super.initState();
    _stream = context.read<ScheduledBlockRepository>().watchDay(widget.date);
  }

  @override
  void didUpdateWidget(covariant DayGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isSameDay(oldWidget.date, widget.date)) {
      setState(() {
        _stream =
            context.read<ScheduledBlockRepository>().watchDay(widget.date);
      });
    }
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _updateAutoScroll(Offset globalPosition) {
    final box = _gridKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final local = box.globalToLocal(globalPosition);

    _autoScrollTimer?.cancel();
    if (local.dy < _autoScrollEdge) {
      _autoScrollTimer =
          Timer.periodic(const Duration(milliseconds: 16), (_) {
        final target = (_scrollController.offset - _autoScrollStep)
            .clamp(0.0, _scrollController.position.maxScrollExtent);
        _scrollController.jumpTo(target);
      });
    } else if (local.dy > box.size.height - _autoScrollEdge) {
      _autoScrollTimer =
          Timer.periodic(const Duration(milliseconds: 16), (_) {
        final target = (_scrollController.offset + _autoScrollStep)
            .clamp(0.0, _scrollController.position.maxScrollExtent);
        _scrollController.jumpTo(target);
      });
    }
  }

  Future<void> _handleDrop(DragPayload payload, Offset globalPosition) async {
    _autoScrollTimer?.cancel();
    final box = _gridKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final local = box.globalToLocal(globalPosition);

    final rawMinutes = (local.dy / pixelsPerMinute).round();
    final snapped = (rawMinutes / 15).round() * 15;
    final maxStart = (24 * 60 - payload.durationMinutes).clamp(0, 24 * 60);
    final clampedMinutes = snapped.clamp(0, maxStart);

    final dayStart =
        DateTime(widget.date.year, widget.date.month, widget.date.day);
    final startLocal = dayStart.add(Duration(minutes: clampedMinutes));
    final endLocal = startLocal.add(Duration(minutes: payload.durationMinutes));

    final repo = context.read<ScheduledBlockRepository>();
    switch (payload) {
      case NewTodoPayload p:
        await repo.scheduleTodo(
          todoId: p.todoId,
          title: p.title,
          startLocal: startLocal,
          endLocal: endLocal,
        );
      case NewHabitOccurrencePayload p:
        await repo.scheduleHabitOccurrence(
          occurrenceId: p.occurrenceId,
          title: p.title,
          startLocal: startLocal,
          endLocal: endLocal,
        );
      case RescheduleBlockPayload p:
        await repo.reschedule(
          blockId: p.blockId,
          startLocal: startLocal,
          endLocal: endLocal,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<CalendarBlock>>(
      stream: _stream,
      builder: (context, snapshot) {
        final blocks = snapshot.data ?? const [];
        final layoutById = {
          for (final l in layoutOverlaps([
            for (final b in blocks)
              LayoutInterval(id: b.id, start: b.startUtc, end: b.endUtc),
          ]))
            l.id: l,
        };

        return DragTarget<DragPayload>(
          onWillAcceptWithDetails: (_) => true,
          onMove: (details) => _updateAutoScroll(details.offset),
          onLeave: (_) => _autoScrollTimer?.cancel(),
          onAcceptWithDetails: (details) =>
              _handleDrop(details.data, details.offset),
          builder: (context, candidateData, rejectedData) {
            return SingleChildScrollView(
              controller: _scrollController,
              child: SizedBox(
                key: _gridKey,
                height: dayHeightPx,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _TimeGutter(),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return Stack(
                            children: [
                              const Positioned.fill(child: _GridLines()),
                              for (final block in blocks)
                                _positionedBlock(
                                  block,
                                  layoutById[block.id],
                                  constraints.maxWidth,
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _positionedBlock(
    CalendarBlock block,
    LayoutResult? layout,
    double availableWidth,
  ) {
    final dayStart =
        DateTime(widget.date.year, widget.date.month, widget.date.day);
    final startMinutes =
        block.startUtc.toLocal().difference(dayStart).inMinutes;
    final durationMinutes = block.endUtc.difference(block.startUtc).inMinutes;
    final top = startMinutes * pixelsPerMinute;
    final height = durationMinutes * pixelsPerMinute;
    final leftFraction = layout?.left ?? 0;
    final widthFraction = layout?.width ?? 1;

    final content = ScheduledBlockWidget(block: block);

    final child = block.isDraggable
        ? LongPressDraggable<DragPayload>(
            // Short, not zero: a block still needs to win the gesture arena
            // against the day-swipe GestureDetector wrapping the grid.
            delay: const Duration(milliseconds: 100),
            data: RescheduleBlockPayload(
              blockId: block.id,
              title: block.title,
              durationMinutes: durationMinutes,
            ),
            feedback: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: availableWidth * widthFraction,
                height: height,
                child: content,
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.3, child: content),
            child: content,
          )
        : content;

    return Positioned(
      top: top,
      height: height,
      left: availableWidth * leftFraction,
      width: availableWidth * widthFraction,
      child: child,
    );
  }
}

class _GridLines extends StatelessWidget {
  const _GridLines();

  @override
  Widget build(BuildContext context) {
    final divider = Theme.of(context).dividerColor.withValues(alpha: 0.4);
    return Column(
      children: [
        for (var i = 0; i < 48; i++)
          Container(
            height: 30 * pixelsPerMinute,
            decoration:
                BoxDecoration(border: Border(top: BorderSide(color: divider))),
          ),
      ],
    );
  }
}

class _TimeGutter extends StatelessWidget {
  const _TimeGutter();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _timeGutterWidth,
      height: dayHeightPx,
      child: Column(
        children: [
          for (var hour = 0; hour < 24; hour++)
            SizedBox(
              height: 60 * pixelsPerMinute,
              child: Padding(
                padding: const EdgeInsets.only(right: 8, top: 2),
                child: Align(
                  alignment: Alignment.topRight,
                  child: Text(
                    _formatHour(hour),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _formatHour(int hour) {
    final period = hour < 12 ? 'AM' : 'PM';
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour $period';
  }
}
