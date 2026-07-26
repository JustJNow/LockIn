/// What's being dragged onto (or within) the calendar grid.
sealed class DragPayload {
  const DragPayload({required this.title, required this.durationMinutes});

  final String title;
  final int durationMinutes;
}

/// From the tray: an unscheduled todo. Dropping creates a new
/// [ScheduledBlocks] row.
class NewTodoPayload extends DragPayload {
  const NewTodoPayload({
    required this.todoId,
    required super.title,
    required super.durationMinutes,
  });

  final String todoId;
}

/// From the tray: an unscheduled habit occurrence. Dropping creates a new
/// [ScheduledBlocks] row.
class NewHabitOccurrencePayload extends DragPayload {
  const NewHabitOccurrencePayload({
    required this.occurrenceId,
    required super.title,
    required super.durationMinutes,
  });

  final String occurrenceId;
}

/// From the grid: an existing local block being moved. Dropping updates its
/// row in place instead of creating a new one; dropping on the tray deletes
/// it (unschedule).
class RescheduleBlockPayload extends DragPayload {
  const RescheduleBlockPayload({
    required this.blockId,
    required super.title,
    required super.durationMinutes,
  });

  final String blockId;
}
