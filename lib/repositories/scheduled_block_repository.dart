import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';
import '../utils/local_date.dart';

class ScheduledBlockRepository {
  ScheduledBlockRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Stream<List<CalendarBlock>> watchDay(DateTime date) =>
      _db.watchDay(formatLocalDate(date));

  /// All-day Google events on [date], for the strip above the grid.
  Stream<List<CalendarBlock>> watchAllDayEvents(DateTime date) =>
      _db.watchAllDayEvents(formatLocalDate(date));

  Future<void> scheduleTodo({
    required String todoId,
    required String title,
    required DateTime startLocal,
    required DateTime endLocal,
  }) {
    return _db.into(_db.scheduledBlocks).insert(
          ScheduledBlocksCompanion.insert(
            id: _uuid.v4(),
            source: BlockSource.local,
            todoId: Value(todoId),
            title: title,
            startUtc: startLocal.toUtc(),
            endUtc: endLocal.toUtc(),
            localDate: formatLocalDate(startLocal),
          ),
        );
  }

  Future<void> scheduleHabitOccurrence({
    required String occurrenceId,
    required String title,
    required DateTime startLocal,
    required DateTime endLocal,
  }) {
    return _db.into(_db.scheduledBlocks).insert(
          ScheduledBlocksCompanion.insert(
            id: _uuid.v4(),
            source: BlockSource.local,
            habitOccurrenceId: Value(occurrenceId),
            title: title,
            startUtc: startLocal.toUtc(),
            endUtc: endLocal.toUtc(),
            localDate: formatLocalDate(startLocal),
          ),
        );
  }

  /// Moves an existing local block to a new time, possibly on a new day.
  Future<void> reschedule({
    required String blockId,
    required DateTime startLocal,
    required DateTime endLocal,
  }) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.scheduledBlocks)..where((b) => b.id.equals(blockId)))
        .write(
      ScheduledBlocksCompanion(
        startUtc: Value(startLocal.toUtc()),
        endUtc: Value(endLocal.toUtc()),
        localDate: Value(formatLocalDate(startLocal)),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }

  /// "Unscheduled" is the absence of a row — dragging a block back to the
  /// tray tombstones it rather than flipping a flag.
  Future<void> unschedule(String blockId) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.scheduledBlocks)..where((b) => b.id.equals(blockId)))
        .write(
      ScheduledBlocksCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }
}
