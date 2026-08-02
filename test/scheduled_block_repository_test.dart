import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';
import 'package:buzzee/repositories/scheduled_block_repository.dart';

void main() {
  late AppDatabase db;
  late ScheduledBlockRepository repository;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repository = ScheduledBlockRepository(db);
    await db.into(db.todos).insert(
          TodosCompanion.insert(
            id: 'todo-1',
            title: 'Read book',
            durationMinutes: 30,
          ),
        );
    await db.into(db.habits).insert(
          HabitsCompanion.insert(
            id: 'habit-1',
            title: 'Gym',
            durationMinutes: 45,
            rrule: 'FREQ=DAILY',
          ),
        );
    await db.into(db.habitOccurrences).insert(
          HabitOccurrencesCompanion.insert(
            id: 'occ-1',
            habitId: 'habit-1',
            occurrenceDate: '2026-07-26',
          ),
        );
  });

  tearDown(() => db.close());

  test('scheduleTodo creates a local block with only todoId set', () async {
    final start = DateTime(2026, 7, 26, 9);
    await repository.scheduleTodo(
      todoId: 'todo-1',
      title: 'Read book',
      startLocal: start,
      endLocal: start.add(const Duration(minutes: 30)),
    );

    final rows = await db.select(db.scheduledBlocks).get();
    expect(rows, hasLength(1));
    expect(rows.single.source, BlockSource.local);
    expect(rows.single.todoId, 'todo-1');
    expect(rows.single.habitOccurrenceId, null);
    expect(rows.single.localDate, '2026-07-26');
  });

  test('scheduleHabitOccurrence creates a local block with only '
      'habitOccurrenceId set', () async {
    final start = DateTime(2026, 7, 26, 7);
    await repository.scheduleHabitOccurrence(
      occurrenceId: 'occ-1',
      title: 'Gym',
      startLocal: start,
      endLocal: start.add(const Duration(minutes: 45)),
    );

    final rows = await db.select(db.scheduledBlocks).get();
    expect(rows, hasLength(1));
    expect(rows.single.todoId, null);
    expect(rows.single.habitOccurrenceId, 'occ-1');
  });

  test('reschedule moves an existing block to a new time and day', () async {
    final start = DateTime(2026, 7, 26, 9);
    await repository.scheduleTodo(
      todoId: 'todo-1',
      title: 'Read book',
      startLocal: start,
      endLocal: start.add(const Duration(minutes: 30)),
    );
    final blockId = (await db.select(db.scheduledBlocks).get()).single.id;

    final newStart = DateTime(2026, 7, 27, 14, 30);
    await repository.reschedule(
      blockId: blockId,
      startLocal: newStart,
      endLocal: newStart.add(const Duration(minutes: 30)),
    );

    final row = (await db.select(db.scheduledBlocks).get()).single;
    expect(row.localDate, '2026-07-27');
    // Drift's sqlite3 backend returns DateTime tagged local even for a
    // column written as UTC — same instant, different `isUtc` flag — so
    // compare moments, not with `==` (which is isUtc-sensitive).
    expect(row.startUtc.isAtSameMomentAs(newStart.toUtc()), true);
  });

  test('unschedule tombstones the block rather than deleting the row',
      () async {
    final start = DateTime(2026, 7, 26, 9);
    await repository.scheduleTodo(
      todoId: 'todo-1',
      title: 'Read book',
      startLocal: start,
      endLocal: start.add(const Duration(minutes: 30)),
    );
    final blockId = (await db.select(db.scheduledBlocks).get()).single.id;

    await repository.unschedule(blockId);

    final allRows = await db.select(db.scheduledBlocks).get();
    expect(allRows, hasLength(1));
    expect(allRows.single.deletedAt == null, false);

    // watchDay's read model excludes tombstoned rows.
    final visible = await repository.watchDay(start).first;
    expect(visible, isEmpty);
  });

  test('a block cannot reference both a todo and a habit occurrence',
      () async {
    await expectLater(
      db.into(db.scheduledBlocks).insert(
            ScheduledBlocksCompanion.insert(
              id: 'bad-block',
              source: BlockSource.local,
              todoId: const Value('todo-1'),
              habitOccurrenceId: const Value('occ-1'),
              title: 'Invalid',
              startUtc: DateTime.utc(2026, 7, 26, 9),
              endUtc: DateTime.utc(2026, 7, 26, 9, 30),
              localDate: '2026-07-26',
            ),
          ),
      throwsA(anything),
    );
  });
}
