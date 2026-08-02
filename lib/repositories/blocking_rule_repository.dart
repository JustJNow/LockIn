import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';
import '../features/blocker/blocker_channel.dart';

/// CRUD over [BlockingRules], keeping the native rule cache in step.
///
/// Drift is the source of truth; the native service can't read SQLite, so every
/// mutation re-pushes the whole rule set over the channel. Pushing the full set
/// rather than a delta means a dropped message self-heals on the next edit.
///
/// Note the plain deletes: `blocking_rules` is a local-only table with no
/// `SyncMeta`. The never-hard-delete invariant exists so tombstones can
/// propagate between devices, and these rows never leave this one.
class BlockingRuleRepository {
  BlockingRuleRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Stream<List<BlockingRule>> watchAll() {
    return (_db.select(_db.blockingRules)
          ..orderBy([(r) => OrderingTerm.asc(r.packageName)]))
        .watch();
  }

  Future<List<BlockingRule>> all() => _db.select(_db.blockingRules).get();

  Future<void> create({
    required String packageName,
    required int quotaMinutes,
    required QuotaWindow window,
  }) async {
    await _db.into(_db.blockingRules).insert(
          BlockingRulesCompanion.insert(
            id: _uuid.v4(),
            packageName: packageName,
            quotaMinutes: quotaMinutes,
            window: window,
          ),
          // The table has a unique key on (packageName, window), so re-adding a
          // rule for an app updates the quota instead of failing.
          onConflict: DoUpdate(
            (_) => BlockingRulesCompanion(
              quotaMinutes: Value(quotaMinutes),
              enabled: const Value(true),
            ),
            target: [_db.blockingRules.packageName, _db.blockingRules.window],
          ),
        );
    await pushToNative();
  }

  Future<void> setQuota(String id, int quotaMinutes) async {
    await (_db.update(_db.blockingRules)..where((r) => r.id.equals(id)))
        .write(BlockingRulesCompanion(quotaMinutes: Value(quotaMinutes)));
    await pushToNative();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await (_db.update(_db.blockingRules)..where((r) => r.id.equals(id)))
        .write(BlockingRulesCompanion(enabled: Value(enabled)));
    await pushToNative();
  }

  Future<void> delete(String id) async {
    await (_db.delete(_db.blockingRules)..where((r) => r.id.equals(id))).go();
    await pushToNative();
  }

  /// Re-sends the full rule set to the native cache. Also called on app start,
  /// so a reinstall or a cleared cache recovers without an edit.
  Future<void> pushToNative() async {
    final rules = await all();
    await BlockerChannel.syncRules([
      for (final rule in rules)
        {
          'packageName': rule.packageName,
          'quotaMinutes': rule.quotaMinutes,
          'window': rule.window.name,
          'enabled': rule.enabled,
        },
    ]);
  }
}
