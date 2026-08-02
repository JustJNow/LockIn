import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';

void main() {
  test('AppDatabase opens an in-memory database and is queryable', () async {
    final db = AppDatabase(NativeDatabase.memory());

    final categories = await db.select(db.categories).get();
    expect(categories, isEmpty);

    await db.into(db.categories).insert(
      CategoriesCompanion.insert(
        id: 'cat-1',
        name: 'Food',
        paletteKey: 'coral',
      ),
    );

    final afterInsert = await db.select(db.categories).get();
    expect(afterInsert, hasLength(1));
    expect(afterInsert.single.name, 'Food');

    await db.close();
  });

  test('rejects a todo referencing a non-existent category (FK pragma is on)',
      () async {
    final db = AppDatabase(NativeDatabase.memory());

    await expectLater(
      db.into(db.todos).insert(
            TodosCompanion.insert(
              id: 'todo-1',
              title: 'Buy groceries',
              durationMinutes: 30,
              categoryId: const Value('does-not-exist'),
            ),
          ),
      throwsA(anything),
    );

    await db.close();
  });
}
