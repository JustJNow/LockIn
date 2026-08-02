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
///
/// Habits carrying a `defaultTimeMinutes` additionally get their occurrences
/// pre-placed on the grid — see [_autoPlaceOccurrences]. Habits without one
/// keep landing in the calendar tray to be dragged manually.
Future<void> generateOccurrences(
  AppDatabase db, {
  int windowDays = defaultOccurrenceWindowDays,
}) async {
  final habits = await (db.select(db.habits)
        ..where((h) => h.active.equals(true) & h.deletedAt.isNull()))
      .get();
  if (habits.isEmpty) return;

  final today = DateTime.now();
  final todayLocal = formatLocalDate(today);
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

    if (missingDates.isNotEmpty) {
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

    if (habit.defaultTimeMinutes != null) {
      await _autoPlaceOccurrences(db, habit, todayLocal);
    }
  }
}

/// Creates a [ScheduledBlocks] row for every occurrence of [habit] on or after
/// [fromDate] that has never had one, placed at the habit's default time.
///
/// Two guards carry the weight here:
///
/// - **"Never had one" includes tombstoned blocks.** "Unscheduled" is the
///   absence of a live block row, so if this only checked live rows, every
///   occurrence the user dragged back to the tray would silently reappear on
///   the grid at the next app open. Un-deletable habits are worse than
///   manually-placed ones.
/// - **Only from today forward.** Backfilling a default time onto occurrences
///   that have already passed would rewrite history.
///
/// Because the filter is "no block ever" rather than "occurrence just created",
/// adding a default time to a habit that already exists takes effect on its
/// upcoming occurrences immediately, instead of doing nothing visible until the
/// 60-day materialisation window rolls past.
Future<void> _autoPlaceOccurrences(
  AppDatabase db,
  Habit habit,
  String fromDate,
) async {
  final everBlocked = db.selectOnly(db.scheduledBlocks)
    ..addColumns([db.scheduledBlocks.habitOccurrenceId])
    ..where(db.scheduledBlocks.habitOccurrenceId.isNotNull());

  final unplaced = await (db.select(db.habitOccurrences)
        ..where((o) =>
            o.habitId.equals(habit.id) &
            o.deletedAt.isNull() &
            o.occurrenceDate.isBiggerOrEqualValue(fromDate) &
            o.id.isNotInQuery(everBlocked)))
      .get();
  if (unplaced.isEmpty) return;

  await db.batch((batch) {
    for (final occurrence in unplaced) {
      final startLocal =
          localDateAt(occurrence.occurrenceDate, habit.defaultTimeMinutes!);
      batch.insert(
        db.scheduledBlocks,
        ScheduledBlocksCompanion.insert(
          id: _uuid.v4(),
          source: BlockSource.local,
          habitOccurrenceId: Value(occurrence.id),
          title: habit.title,
          startUtc: startLocal.toUtc(),
          endUtc: startLocal
              .add(Duration(minutes: habit.durationMinutes))
              .toUtc(),
          localDate: occurrence.occurrenceDate,
        ),
      );
    }
  });
}
