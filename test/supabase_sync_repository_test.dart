import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';
import 'package:buzzee/repositories/supabase_sync_repository.dart';
import 'package:buzzee/repositories/todo_repository.dart';
import 'package:buzzee/services/supabase/sync_model.dart';

SyncTableSpec specFor(String name) =>
    syncTables.firstWhere((s) => s.name == name);

String iso(DateTime value) => value.toUtc().toIso8601String();

void main() {
  late AppDatabase db;
  late SupabaseSyncRepository repo;
  final todosSpec = specFor('todos');
  final categoriesSpec = specFor('categories');

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = SupabaseSyncRepository(db);
  });

  tearDown(() => db.close());

  Future<void> insertCategory(String id) => db.into(db.categories).insert(
        CategoriesCompanion.insert(id: id, name: 'Fitness', paletteKey: 'sage'),
      );

  Map<String, dynamic> remoteTodo({
    String id = 't1',
    String title = 'From the server',
    required DateTime updatedAt,
    DateTime? deletedAt,
    String? categoryId,
  }) =>
      {
        'id': id,
        'title': title,
        'notes': null,
        'duration_minutes': 30,
        'category_id': categoryId,
        'completed_at': null,
        'created_at': iso(updatedAt),
        'updated_at': iso(updatedAt),
        'deleted_at': deletedAt == null ? null : iso(deletedAt),
      };

  group('push selection', () {
    test('a locally created row is dirty and carries user_id', () async {
      await TodoRepository(db).create(title: 'Write report', durationMinutes: 60);

      final rows = await repo.dirtyRows(todosSpec, 'user-1');
      expect(rows, hasLength(1));
      expect(rows.single.payload['title'], 'Write report');
      expect(rows.single.payload['user_id'], 'user-1');
      // Converted for Postgres, not raw Drift values.
      expect(rows.single.payload['updated_at'], isA<String>());
      expect(rows.single.payload.containsKey('dirty'), isFalse);
    });

    test('clearing dirty removes it from the queue', () async {
      await TodoRepository(db).create(title: 'Write report', durationMinutes: 60);
      final row = (await repo.dirtyRows(todosSpec, 'u')).single;

      expect(await repo.clearDirty(todosSpec, row.id, row.updatedAtSeconds),
          isTrue);
      expect(await repo.dirtyRows(todosSpec, 'u'), isEmpty);
      expect(await repo.pendingCount(), 0);
    });

    test('an edit made mid-push is not silently dropped', () async {
      // The compare-and-swap. Selecting a row, then the user edits it, then the
      // upload completes: clearing `dirty` unconditionally would lose that edit
      // forever, because nothing would ever mark the row again.
      final todos = TodoRepository(db);
      await todos.create(title: 'Write report', durationMinutes: 60);
      final row = (await repo.dirtyRows(todosSpec, 'u')).single;

      // updated_at has one-second resolution.
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await todos.update(row.id, title: 'Write report v2', durationMinutes: 60);

      final cleared =
          await repo.clearDirty(todosSpec, row.id, row.updatedAtSeconds);

      expect(cleared, isFalse, reason: 'the swap must miss');
      final stillDirty = await repo.dirtyRows(todosSpec, 'u');
      expect(stillDirty, hasLength(1));
      expect(stillDirty.single.payload['title'], 'Write report v2');
    });

    test('pendingCount spans every table', () async {
      await insertCategory('c1');
      await TodoRepository(db).create(title: 'Write report', durationMinutes: 60);
      expect(await repo.pendingCount(), 2);
      expect(await repo.watchPendingCount().first, 2);
    });
  });

  group('pull', () {
    test('a new remote row is inserted clean', () async {
      final applied = await repo.applyRemote(
        todosSpec,
        remoteTodo(updatedAt: DateTime.utc(2026, 8, 2, 12)),
      );

      expect(applied, isTrue);
      final todo = (await db.select(db.todos).get()).single;
      expect(todo.title, 'From the server');
      // Clean, or the pusher would send it straight back and the two devices
      // would ping-pong forever.
      expect(todo.dirty, isFalse);
      expect(await repo.pendingCount(), 0);
    });

    test('a newer remote row overwrites the local one', () async {
      await repo.applyRemote(
        todosSpec,
        remoteTodo(updatedAt: DateTime.utc(2026, 8, 2, 12)),
      );
      await repo.applyRemote(
        todosSpec,
        remoteTodo(
          title: 'Edited elsewhere',
          updatedAt: DateTime.utc(2026, 8, 2, 13),
        ),
      );

      final todos = await db.select(db.todos).get();
      expect(todos, hasLength(1), reason: 'upsert, not insert');
      expect(todos.single.title, 'Edited elsewhere');
    });

    test('a stale remote row does not clobber a newer local edit', () async {
      final todos = TodoRepository(db);
      await todos.create(title: 'Local wins', durationMinutes: 30);
      final id = (await db.select(db.todos).get()).single.id;

      final applied = await repo.applyRemote(
        todosSpec,
        remoteTodo(
          id: id,
          title: 'Stale server copy',
          updatedAt: DateTime.utc(2020),
        ),
      );

      expect(applied, isFalse);
      expect((await db.select(db.todos).get()).single.title, 'Local wins');
    });

    test('re-applying the same row five times changes nothing', () async {
      final row = remoteTodo(updatedAt: DateTime.utc(2026, 8, 2, 12));
      for (var i = 0; i < 5; i++) {
        await repo.applyRemote(todosSpec, row);
      }
      expect(await db.select(db.todos).get(), hasLength(1));
    });

    test('a remote tombstone propagates', () async {
      await repo.applyRemote(
        todosSpec,
        remoteTodo(updatedAt: DateTime.utc(2026, 8, 2, 12)),
      );
      await repo.applyRemote(
        todosSpec,
        remoteTodo(
          updatedAt: DateTime.utc(2026, 8, 2, 13),
          deletedAt: DateTime.utc(2026, 8, 2, 13),
        ),
      );

      final todo = (await db.select(db.todos).get()).single;
      expect(todo.deletedAt, isNotNull);
      // Tombstoned, never hard-deleted.
      expect(await db.watchUnscheduledTodos().first, isEmpty);
    });

    test('applying in FK order succeeds where the reverse would fail',
        () async {
      // PRAGMA foreign_keys is on, so a todo referencing an unknown category
      // is rejected outright. This is why syncTables is ordered.
      final at = DateTime.utc(2026, 8, 2, 12);
      await repo.applyRemoteBatch(categoriesSpec, [
        {
          'id': 'c1',
          'name': 'Fitness',
          'palette_key': 'sage',
          'sort_order': 0,
          'created_at': iso(at),
          'updated_at': iso(at),
          'deleted_at': null,
        },
      ]);
      await repo.applyRemoteBatch(
        todosSpec,
        [remoteTodo(updatedAt: at, categoryId: 'c1')],
      );

      expect((await db.select(db.todos).get()).single.categoryId, 'c1');
    });

    test('a todo arriving before its category is rejected, not corrupted',
        () async {
      await expectLater(
        repo.applyRemoteBatch(
          todosSpec,
          [remoteTodo(updatedAt: DateTime.utc(2026, 8, 2), categoryId: 'ghost')],
        ),
        throwsA(anything),
      );
      expect(await db.select(db.todos).get(), isEmpty);
    });
  });

  group('watermarks', () {
    test('round-trip and clear', () async {
      expect(await repo.watermark(todosSpec), null);

      final at = DateTime.utc(2026, 8, 2, 12);
      await repo.setWatermark(todosSpec, at);
      expect(await repo.watermark(todosSpec), at);

      // Per-table, not global.
      expect(await repo.watermark(categoriesSpec), null);

      await repo.clearWatermarks();
      expect(await repo.watermark(todosSpec), null);
    });
  });

  group('account switch', () {
    test('markEverythingDirty re-queues rows already synced', () async {
      // Signing in as a different user must re-upload everything: those rows
      // are clean from a sync to an account the new one cannot see.
      await TodoRepository(db).create(title: 'Write report', durationMinutes: 60);
      final row = (await repo.dirtyRows(todosSpec, 'u')).single;
      await repo.clearDirty(todosSpec, row.id, row.updatedAtSeconds);
      expect(await repo.pendingCount(), 0);

      await repo.markEverythingDirty();

      expect(await repo.pendingCount(), 1);
    });
  });
}
