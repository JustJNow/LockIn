import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';

class CategoryRepository {
  CategoryRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Stream<List<Category>> watchAll() {
    return (_db.select(_db.categories)
          ..where((c) => c.deletedAt.isNull())
          ..orderBy([
            (c) => OrderingTerm.asc(c.sortOrder),
            (c) => OrderingTerm.asc(c.name),
          ]))
        .watch();
  }

  Future<void> create({required String name, required String paletteKey}) {
    return _db.into(_db.categories).insert(
          CategoriesCompanion.insert(
            id: _uuid.v4(),
            name: name,
            paletteKey: paletteKey,
          ),
        );
  }

  /// Soft-deletes the category and detaches its todos/habits in one
  /// transaction — see [AppDatabase.softDeleteCategory].
  Future<void> softDelete(String id) => _db.softDeleteCategory(id);
}
