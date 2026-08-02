// drift and matcher both export isNull/isNotNull; the matcher versions are the
// ones a test wants at the top level. Column predicates use the `.isNull()`
// method, which is unaffected.
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';
import 'package:buzzee/repositories/scheduled_block_repository.dart';
import 'package:buzzee/services/occurrence_generator.dart';
import 'package:buzzee/utils/local_date.dart';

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

  group('default time auto-placement', () {
    Future<void> insertHabit(
      AppDatabase db, {
      required String id,
      int? defaultTimeMinutes,
    }) {
      return db.into(db.habits).insert(
            HabitsCompanion.insert(
              id: id,
              title: 'Meditate',
              durationMinutes: 20,
              rrule: 'FREQ=DAILY',
              defaultTimeMinutes: Value(defaultTimeMinutes),
            ),
          );
    }

    test('places every upcoming occurrence at the habit default time',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      await insertHabit(db, id: 'h', defaultTimeMinutes: 8 * 60 + 30);

      await generateOccurrences(db, windowDays: 5);

      final occurrences = await db.select(db.habitOccurrences).get();
      final blocks = await db.select(db.scheduledBlocks).get();
      expect(blocks.length, occurrences.length);

      for (final block in blocks) {
        expect(block.source, BlockSource.local);
        expect(block.todoId, isNull);
        expect(block.habitOccurrenceId, isNotNull);
        expect(block.title, 'Meditate');

        final startLocal = block.startUtc.toLocal();
        expect(startLocal.hour, 8);
        expect(startLocal.minute, 30);
        expect(block.endUtc.difference(block.startUtc).inMinutes, 20);
        // local_date must agree with the wall-clock start, not the UTC one.
        expect(block.localDate, formatLocalDate(startLocal));
      }

      await db.close();
    });

    test('a habit with no default time places nothing', () async {
      final db = AppDatabase(NativeDatabase.memory());
      await insertHabit(db, id: 'h');

      await generateOccurrences(db, windowDays: 5);

      expect(await db.select(db.habitOccurrences).get(), isNotEmpty);
      expect(await db.select(db.scheduledBlocks).get(), isEmpty);

      await db.close();
    });

    test('re-running does not duplicate blocks', () async {
      final db = AppDatabase(NativeDatabase.memory());
      await insertHabit(db, id: 'h', defaultTimeMinutes: 9 * 60);

      await generateOccurrences(db, windowDays: 5);
      final firstRun = (await db.select(db.scheduledBlocks).get()).length;
      expect(firstRun, greaterThan(0));

      await generateOccurrences(db, windowDays: 5);
      expect((await db.select(db.scheduledBlocks).get()).length, firstRun);

      await db.close();
    });

    test('does not resurrect a block the user dragged back to the tray',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      await insertHabit(db, id: 'h', defaultTimeMinutes: 9 * 60);
      await generateOccurrences(db, windowDays: 5);

      final blocks = await db.select(db.scheduledBlocks).get();
      final unscheduled = blocks.first;
      await ScheduledBlockRepository(db).unschedule(unscheduled.id);

      await generateOccurrences(db, windowDays: 5);

      // Tombstoned, still exactly one row for that occurrence, still deleted.
      final after = await (db.select(db.scheduledBlocks)
            ..where((b) =>
                b.habitOccurrenceId.equals(unscheduled.habitOccurrenceId!)))
          .get();
      expect(after, hasLength(1));
      expect(after.single.deletedAt, isNotNull);
      expect((await db.select(db.scheduledBlocks).get()).length, blocks.length);

      await db.close();
    });

    test('leaves a block the user moved where they put it', () async {
      final db = AppDatabase(NativeDatabase.memory());
      await insertHabit(db, id: 'h', defaultTimeMinutes: 9 * 60);
      await generateOccurrences(db, windowDays: 5);

      final block = (await db.select(db.scheduledBlocks).get()).first;
      final movedStart = block.startUtc.toLocal().add(const Duration(hours: 4));
      await ScheduledBlockRepository(db).reschedule(
        blockId: block.id,
        startLocal: movedStart,
        endLocal: movedStart.add(const Duration(minutes: 20)),
      );

      await generateOccurrences(db, windowDays: 5);

      final after = await (db.select(db.scheduledBlocks)
            ..where((b) => b.id.equals(block.id)))
          .getSingle();
      expect(after.startUtc.toLocal().hour, 13);

      await db.close();
    });

    test('does not backfill occurrences that have already passed', () async {
      final db = AppDatabase(NativeDatabase.memory());
      await insertHabit(db, id: 'h', defaultTimeMinutes: 9 * 60);

      final yesterday =
          formatLocalDate(DateTime.now().subtract(const Duration(days: 1)));
      await db.into(db.habitOccurrences).insert(
            HabitOccurrencesCompanion.insert(
              id: 'past',
              habitId: 'h',
              occurrenceDate: yesterday,
            ),
          );

      await generateOccurrences(db, windowDays: 5);

      final blocks = await (db.select(db.scheduledBlocks)
            ..where((b) => b.habitOccurrenceId.equals('past')))
          .get();
      expect(blocks, isEmpty);

      await db.close();
    });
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
