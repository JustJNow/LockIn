import 'package:drift/drift.dart';
import 'package:rrule/rrule.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';
import '../utils/local_date.dart';

const _uuid = Uuid();
const defaultOccurrenceWindowDays = 60;

/// Materialises [Habits] occurrences for a rolling window, from each habit's
/// creation date through [windowDays] ahead of today.
///
/// Idempotent: only inserts dates that don't already have a row for that
/// habit, so it is safe to call on every app open without duplicating rows
/// or resetting occurrences that already have a non-pending status.
Future<void> generateOccurrences(
  AppDatabase db, {
  int windowDays = defaultOccurrenceWindowDays,
}) async {
  final habits = await (db.select(db.habits)
        ..where((h) => h.active.equals(true) & h.deletedAt.isNull()))
      .get();
  if (habits.isEmpty) return;

  final today = DateTime.now();
  final todayUtc = DateTime.utc(today.year, today.month, today.day);
  final windowEnd = todayUtc.add(Duration(days: windowDays));

  for (final habit in habits) {
    // Habits.rrule stores the bare value (e.g. 'FREQ=DAILY'), matching the
    // schema's documented format — the rrule package parses full iCal
    // property lines, so the RRULE: prefix is added here, not persisted.
    final rule = RecurrenceRule.fromString('RRULE:${habit.rrule}');
    final createdAtLocal = habit.createdAt.toLocal();
    final start = DateTime.utc(
      createdAtLocal.year,
      createdAtLocal.month,
      createdAtLocal.day,
    );

    final instances = rule.getAllInstances(
      start: start,
      before: windowEnd.add(const Duration(days: 1)),
    );

    final existing = await (db.select(db.habitOccurrences)
          ..where((o) => o.habitId.equals(habit.id) & o.deletedAt.isNull()))
        .get();
    final existingDates = existing.map((o) => o.occurrenceDate).toSet();

    final missingDates = instances
        .map(formatLocalDate)
        .where((date) => !existingDates.contains(date))
        .toSet();
    if (missingDates.isEmpty) continue;

    await db.batch((batch) {
      batch.insertAll(db.habitOccurrences, [
        for (final date in missingDates)
          HabitOccurrencesCompanion.insert(
            id: _uuid.v4(),
            habitId: habit.id,
            occurrenceDate: date,
          ),
      ]);
    });
  }
}
