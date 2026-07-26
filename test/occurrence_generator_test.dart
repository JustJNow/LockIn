import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lockin/data/database.dart';
import 'package:lockin/services/occurrence_generator.dart';

void main() {
  test(
      'generates missing occurrences idempotently without touching '
      'existing status', () async {
    final db = AppDatabase(NativeDatabase.memory());

    await db.into(db.habits).insert(
          HabitsCompanion.insert(
            id: 'habit-1',
            title: 'Drink water',
            durationMinutes: 5,
            rrule: 'FREQ=DAILY',
          ),
        );

    await generateOccurrences(db, windowDays: 10);
    final firstRun = await db.select(db.habitOccurrences).get();
    expect(firstRun, isNotEmpty);
    final countAfterFirstRun = firstRun.length;

    final sorted = [...firstRun]
      ..sort((a, b) => a.occurrenceDate.compareTo(b.occurrenceDate));
    final first = sorted.first;
    await (db.update(db.habitOccurrences)..where((o) => o.id.equals(first.id)))
        .write(const HabitOccurrencesCompanion(
      status: Value(OccurrenceStatus.done),
    ));

    // Re-running must not duplicate rows or reset the completed one.
    await generateOccurrences(db, windowDays: 10);
    final secondRun = await db.select(db.habitOccurrences).get();
    expect(secondRun.length, countAfterFirstRun);

    final stillDone = secondRun.firstWhere((o) => o.id == first.id);
    expect(stillDone.status, OccurrenceStatus.done);

    await db.close();
  });

  test('an inactive habit does not receive new occurrences', () async {
    final db = AppDatabase(NativeDatabase.memory());

    await db.into(db.habits).insert(
          HabitsCompanion.insert(
            id: 'habit-2',
            title: 'Paused habit',
            durationMinutes: 5,
            rrule: 'FREQ=DAILY',
            active: const Value(false),
          ),
        );

    await generateOccurrences(db, windowDays: 10);
    final occurrences = await db.select(db.habitOccurrences).get();
    expect(occurrences, isEmpty);

    await db.close();
  });

  test('a Mon/Wed/Fri habit only materialises those weekdays', () async {
    final db = AppDatabase(NativeDatabase.memory());

    await db.into(db.habits).insert(
          HabitsCompanion.insert(
            id: 'habit-3',
            title: 'Gym',
            durationMinutes: 45,
            rrule: 'FREQ=WEEKLY;BYDAY=MO,WE,FR',
          ),
        );

    await generateOccurrences(db, windowDays: 13);
    final occurrences = await db.select(db.habitOccurrences).get();

    for (final occurrence in occurrences) {
      final date = DateTime.parse(occurrence.occurrenceDate);
      expect(
        [DateTime.monday, DateTime.wednesday, DateTime.friday],
        contains(date.weekday),
      );
    }

    await db.close();
  });
}
