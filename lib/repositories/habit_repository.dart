import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';
import '../services/occurrence_generator.dart';
import '../utils/local_date.dart';

/// A habit joined with its occurrence for a specific day — the flat shape
/// both the Home screen's habits section and the calendar tray consume.
class HabitOccurrenceEntry {
  const HabitOccurrenceEntry({required this.habit, required this.occurrence});

  final Habit habit;
  final HabitOccurrence occurrence;
}

class HabitRepository {
  HabitRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  /// Today's unscheduled occurrences — the Home screen's "Habits" section.
  /// Once an occurrence is scheduled it moves to the calendar grid instead
  /// (Home's "Scheduled" section), so this stays consistent with
  /// [watchUnscheduledOccurrences] rather than a separate query.
  Stream<List<HabitOccurrenceEntry>> watchToday() =>
      watchUnscheduledOccurrences(todayLocalDate());

  /// Active habits' occurrences on [localDate] with no [ScheduledBlocks] row
  /// — the calendar tray's habit chips for that day.
  Stream<List<HabitOccurrenceEntry>> watchUnscheduledOccurrences(
    String localDate,
  ) {
    final scheduled = _db.selectOnly(_db.scheduledBlocks)
      ..addColumns([_db.scheduledBlocks.habitOccurrenceId])
      ..where(_db.scheduledBlocks.habitOccurrenceId.isNotNull() &
          _db.scheduledBlocks.deletedAt.isNull());

    final query = _db.select(_db.habitOccurrences).join([
      innerJoin(
        _db.habits,
        _db.habits.id.equalsExp(_db.habitOccurrences.habitId),
      ),
    ])
      ..where(
        _db.habitOccurrences.occurrenceDate.equals(localDate) &
            _db.habitOccurrences.deletedAt.isNull() &
            _db.habits.active.equals(true) &
            _db.habits.deletedAt.isNull() &
            _db.habitOccurrences.id.isNotInQuery(scheduled),
      )
      ..orderBy([OrderingTerm.asc(_db.habits.title)]);

    return query.watch().map(
          (rows) => [
            for (final row in rows)
              HabitOccurrenceEntry(
                habit: row.readTable(_db.habits),
                occurrence: row.readTable(_db.habitOccurrences),
              ),
          ],
        );
  }

  /// [defaultTimeMinutes] is minutes past local midnight, or null to leave the
  /// habit unplaced. When set, generation pre-places each occurrence on the
  /// grid at that time instead of dropping it in the tray.
  Future<void> create({
    required String title,
    required int durationMinutes,
    required String rrule,
    int? defaultTimeMinutes,
    String? categoryId,
  }) async {
    await _db.into(_db.habits).insert(
          HabitsCompanion.insert(
            id: _uuid.v4(),
            title: title,
            durationMinutes: durationMinutes,
            rrule: rrule,
            defaultTimeMinutes: Value(defaultTimeMinutes),
            categoryId: Value(categoryId),
          ),
        );
    await generateOccurrences(_db);
  }

  /// Changing [defaultTimeMinutes] places upcoming occurrences that have never
  /// been on the grid. Blocks the user has already positioned — or dragged
  /// back to the tray — are left exactly where they are.
  Future<void> update(
    String id, {
    required String title,
    required int durationMinutes,
    required String rrule,
    int? defaultTimeMinutes,
    String? categoryId,
    required bool active,
  }) async {
    final now = DateTime.now().toUtc();
    await (_db.update(_db.habits)..where((h) => h.id.equals(id))).write(
      HabitsCompanion(
        title: Value(title),
        durationMinutes: Value(durationMinutes),
        rrule: Value(rrule),
        defaultTimeMinutes: Value(defaultTimeMinutes),
        categoryId: Value(categoryId),
        active: Value(active),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
    if (active) await generateOccurrences(_db);
  }

  /// Soft-deletes a habit. Never a hard delete — matching the tombstone
  /// invariant for every syncable table.
  Future<void> softDelete(String id) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.habits)..where((h) => h.id.equals(id))).write(
      HabitsCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }

  Future<void> setOccurrenceStatus(
    String occurrenceId,
    OccurrenceStatus status,
  ) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.habitOccurrences)
          ..where((o) => o.id.equals(occurrenceId)))
        .write(
      HabitOccurrencesCompanion(
        status: Value(status),
        completedAt: Value(status == OccurrenceStatus.done ? now : null),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }

  Future<int> currentStreak(String habitId) =>
      _db.currentStreak(habitId, todayLocalDate());
}
