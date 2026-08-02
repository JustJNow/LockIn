import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';
import 'package:buzzee/repositories/google_sync_repository.dart';
import 'package:buzzee/repositories/scheduled_block_repository.dart';
import 'package:buzzee/repositories/todo_repository.dart';
import 'package:buzzee/services/google/google_event_mapper.dart';

GoogleBlockRow _row({
  String eventId = 'evt',
  String title = 'Standup',
  String localDate = '2026-08-03',
  int startHour = 9,
  int endHour = 10,
  bool isAllDay = false,
}) {
  final day = DateTime.parse(localDate);
  return GoogleBlockRow(
    googleEventId: eventId,
    googleCalendarId: 'primary',
    title: title,
    startUtc: DateTime(day.year, day.month, day.day, startHour).toUtc(),
    endUtc: DateTime(day.year, day.month, day.day, endHour).toUtc(),
    localDate: localDate,
    isAllDay: isAllDay,
  );
}

void main() {
  late AppDatabase db;
  late GoogleSyncRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = GoogleSyncRepository(db);
  });

  tearDown(() => db.close());

  Future<List<ScheduledBlock>> allBlocks() => db.select(db.scheduledBlocks).get();

  group('applyPulledEvent', () {
    test('inserts a mirrored block on first pull', () async {
      await repo.applyPulledEvent('evt', [_row()]);

      final blocks = await allBlocks();
      expect(blocks, hasLength(1));
      expect(blocks.single.source, BlockSource.google);
      expect(blocks.single.googleEventId, 'evt');
      expect(blocks.single.todoId, null);
      expect(blocks.single.habitOccurrenceId, null);
      // A mirror is not a local change; it must never enter a push queue.
      expect(blocks.single.dirty, isFalse);
    });

    test('re-pulling the same event does not duplicate it', () async {
      for (var i = 0; i < 5; i++) {
        await repo.applyPulledEvent('evt', [_row()]);
      }
      expect(await allBlocks(), hasLength(1));
    });

    test('an edit upstream updates the existing row in place', () async {
      await repo.applyPulledEvent('evt', [_row()]);
      final before = (await allBlocks()).single;

      await repo.applyPulledEvent(
        'evt',
        [_row(title: 'Standup (moved)', startHour: 11, endHour: 12)],
      );

      final after = (await allBlocks()).single;
      expect(after.id, before.id, reason: 'same row, not a replacement');
      expect(after.title, 'Standup (moved)');
      expect(after.startUtc.toLocal().hour, 11);
    });

    test('a multi-day event keys on (eventId, localDate)', () async {
      await repo.applyPulledEvent('trip', [
        _row(eventId: 'trip', localDate: '2026-08-03', isAllDay: true),
        _row(eventId: 'trip', localDate: '2026-08-04', isAllDay: true),
        _row(eventId: 'trip', localDate: '2026-08-05', isAllDay: true),
      ]);

      expect(await allBlocks(), hasLength(3));

      // Idempotent across the whole set, not just a single row.
      await repo.applyPulledEvent('trip', [
        _row(eventId: 'trip', localDate: '2026-08-03', isAllDay: true),
        _row(eventId: 'trip', localDate: '2026-08-04', isAllDay: true),
        _row(eventId: 'trip', localDate: '2026-08-05', isAllDay: true),
      ]);
      expect(await allBlocks(), hasLength(3));
    });

    test('shortening a multi-day event tombstones the days it dropped',
        () async {
      await repo.applyPulledEvent('trip', [
        _row(eventId: 'trip', localDate: '2026-08-03'),
        _row(eventId: 'trip', localDate: '2026-08-04'),
        _row(eventId: 'trip', localDate: '2026-08-05'),
      ]);

      await repo.applyPulledEvent('trip', [
        _row(eventId: 'trip', localDate: '2026-08-03'),
      ]);

      final live = await db.watchAllDayEvents('2026-08-04').first;
      expect(live, isEmpty);
      expect(await db.watchDay('2026-08-04').first, isEmpty);
      // Tombstoned rather than deleted — scheduled_blocks is syncable.
      expect(await allBlocks(), hasLength(3));
    });

    test('a deletion undone upstream revives the tombstoned row', () async {
      await repo.applyPulledEvent('evt', [_row()]);
      await repo.tombstoneGoogleEvent('evt');
      expect(await db.watchDay('2026-08-03').first, isEmpty);

      await repo.applyPulledEvent('evt', [_row()]);

      expect(await db.watchDay('2026-08-03').first, hasLength(1));
      expect(await allBlocks(), hasLength(1), reason: 'revived, not re-added');
    });

    test('all-day rows reach the strip, not the grid', () async {
      await repo.applyPulledEvent('bday', [
        _row(eventId: 'bday', title: 'Birthday', isAllDay: true),
      ]);

      expect(await db.watchDay('2026-08-03').first, isEmpty);
      final strip = await db.watchAllDayEvents('2026-08-03').first;
      expect(strip, hasLength(1));
      expect(strip.single.title, 'Birthday');
      expect(strip.single.isAllDay, isTrue);
    });
  });

  group('ownedGoogleEventIds', () {
    test('collects ids from both local blocks and habit masters', () async {
      await db.into(db.habits).insert(
            HabitsCompanion.insert(
              id: 'h1',
              title: 'Meditate',
              durationMinutes: 20,
              rrule: 'FREQ=DAILY',
              googleEventId: const Value('habit-master'),
            ),
          );
      await db.into(db.todos).insert(
            TodosCompanion.insert(
              id: 't1',
              title: 'Write report',
              durationMinutes: 60,
            ),
          );
      await db.into(db.scheduledBlocks).insert(
            ScheduledBlocksCompanion.insert(
              id: 'b1',
              source: BlockSource.local,
              todoId: const Value('t1'),
              title: 'Write report',
              startUtc: DateTime.utc(2026, 8, 3, 9),
              endUtc: DateTime.utc(2026, 8, 3, 10),
              localDate: '2026-08-03',
              googleEventId: const Value('todo-event'),
            ),
          );

      expect(await repo.ownedGoogleEventIds(), {'habit-master', 'todo-event'});
    });

    test('excludes mirrored Google blocks', () async {
      // Treating a mirror as "ours" would make the next pull skip it, freezing
      // it at whatever it looked like when it first arrived.
      await repo.applyPulledEvent('external', [_row(eventId: 'external')]);
      expect(await repo.ownedGoogleEventIds(), isEmpty);
    });
  });

  group('push selection', () {
    Future<String> insertTodoBlock() async {
      final todos = TodoRepository(db);
      await todos.create(title: 'Write report', durationMinutes: 60);
      final todo = (await db.select(db.todos).get()).single;

      await ScheduledBlockRepository(db).scheduleTodo(
        todoId: todo.id,
        title: todo.title,
        startLocal: DateTime(2026, 8, 3, 9),
        endLocal: DateTime(2026, 8, 3, 10),
      );
      return (await allBlocks()).single.id;
    }

    test('a newly scheduled block is pending', () async {
      await insertTodoBlock();
      expect(await repo.pendingBlocks(), hasLength(1));
      expect(await repo.watchPendingCount().first, 1);
    });

    test('a synced block stops being pending', () async {
      final blockId = await insertTodoBlock();
      final block = (await allBlocks()).single;

      await repo.markBlockSynced(blockId, block.updatedAt,
          googleEventId: 'evt', googleCalendarId: 'primary');

      expect(await repo.pendingBlocks(), isEmpty);
      expect(await repo.watchPendingCount().first, 0);
    });

    test('marking synced does not disturb updatedAt', () async {
      // Bumping it would push the watermark behind the row again and the
      // pusher would loop on the same block forever.
      final blockId = await insertTodoBlock();
      final before = (await allBlocks()).single;

      await repo.markBlockSynced(blockId, before.updatedAt,
          googleEventId: 'evt');

      final after = (await allBlocks()).single;
      expect(after.updatedAt, before.updatedAt);
      expect(after.googleEventId, 'evt');
      expect(after.googleSyncedAt, before.updatedAt);
    });

    test('editing a synced block makes it pending again', () async {
      final blockId = await insertTodoBlock();
      final block = (await allBlocks()).single;
      await repo.markBlockSynced(blockId, block.updatedAt,
          googleEventId: 'evt');

      // updatedAt has one-second resolution, so a same-second reschedule would
      // not register — the pusher's debounce is what keeps that unreachable.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await ScheduledBlockRepository(db).reschedule(
        blockId: blockId,
        startLocal: DateTime(2026, 8, 3, 14),
        endLocal: DateTime(2026, 8, 3, 15),
      );

      expect(await repo.pendingBlocks(), hasLength(1));
    });

    test('unscheduling a synced block makes it pending as a deletion',
        () async {
      final blockId = await insertTodoBlock();
      final block = (await allBlocks()).single;
      await repo.markBlockSynced(blockId, block.updatedAt,
          googleEventId: 'evt');

      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await ScheduledBlockRepository(db).unschedule(blockId);

      final pending = await repo.pendingBlocks();
      expect(pending, hasLength(1));
      expect(pending.single.deletedAt, isNotNull);
      expect(pending.single.googleEventId, 'evt');
    });

    test('mirrored Google blocks are never pushed back upstream', () async {
      // The echo loop this prevents: push -> pull -> treat as local -> push.
      await repo.applyPulledEvent('external', [_row(eventId: 'external')]);
      expect(await repo.pendingBlocks(), isEmpty);
      expect(await repo.watchPendingCount().first, 0);
    });
  });

  group('resetGoogleState', () {
    test('clears ids and watermarks and tombstones mirrors', () async {
      await db.into(db.habits).insert(
            HabitsCompanion.insert(
              id: 'h1',
              title: 'Meditate',
              durationMinutes: 20,
              rrule: 'FREQ=DAILY',
              googleEventId: const Value('habit-master'),
              googleSyncedAt: Value(DateTime.utc(2026, 8, 1)),
            ),
          );
      await repo.applyPulledEvent('external', [_row(eventId: 'external')]);

      await repo.resetGoogleState();

      expect(await repo.ownedGoogleEventIds(), isEmpty);
      expect((await db.select(db.habits).get()).single.googleSyncedAt, null);
      expect(await db.watchDay('2026-08-03').first, isEmpty);
      // Tombstoned, not hard-deleted.
      expect(await allBlocks(), hasLength(1));
    });
  });
}
