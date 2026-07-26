import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';

class TodoRepository {
  TodoRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  /// Incomplete todos with no [ScheduledBlocks] row — see
  /// [AppDatabase.watchUnscheduledTodos].
  Stream<List<Todo>> watchUnscheduled() => _db.watchUnscheduledTodos();

  Future<void> create({
    required String title,
    String? notes,
    required int durationMinutes,
    String? categoryId,
  }) {
    return _db.into(_db.todos).insert(
          TodosCompanion.insert(
            id: _uuid.v4(),
            title: title,
            notes: Value(notes),
            durationMinutes: durationMinutes,
            categoryId: Value(categoryId),
          ),
        );
  }

  Future<void> update(
    String id, {
    required String title,
    String? notes,
    required int durationMinutes,
    String? categoryId,
  }) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        title: Value(title),
        notes: Value(notes),
        durationMinutes: Value(durationMinutes),
        categoryId: Value(categoryId),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }

  Future<void> setCompleted(String id, bool completed) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        completedAt: Value(completed ? now : null),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }

  /// Soft-deletes a todo. Never a hard delete — see the tombstone invariant
  /// in database.dart.
  Future<void> softDelete(String id) {
    final now = DateTime.now().toUtc();
    return (_db.update(_db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ),
    );
  }
}
