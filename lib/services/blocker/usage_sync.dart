import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../data/database.dart';
import '../../features/blocker/blocker_channel.dart';

const _uuid = Uuid();

/// How long usage samples are kept. They exist for the "today" readout, and
/// CLAUDE.md calls for pruning after a few days rather than growing forever.
const usageRetentionDays = 3;

/// Moves usage from the native store into `app_usage_samples`.
///
/// Native accrues quota time whether or not Buzzee is running, so this is the
/// catch-up: called on app resume, it drains what accumulated and folds it into
/// Drift for display.
class UsageSync {
  UsageSync(this._db);

  final AppDatabase _db;

  /// Drains native counters into Drift, then prunes old rows.
  ///
  /// Upserts on `(packageName, windowStartUtc)` rather than inserting. Native
  /// deliberately keeps the *current* window's counter when draining — clearing
  /// it would reset the quota every time the app was opened — so the same live
  /// bucket arrives again on the next drain and must overwrite its row, not add
  /// a second one.
  Future<void> drain() async {
    final drained = await BlockerChannel.drainUsage();
    if (drained.isNotEmpty) {
      await _db.transaction(() async {
        for (final sample in drained) {
          await _upsert(sample);
        }
      });
    }
    await prune();
  }

  Future<void> _upsert(DrainedUsage sample) async {
    final windowStart = DateTime.fromMillisecondsSinceEpoch(
      sample.windowStartMillis,
      isUtc: true,
    );

    final existing = await (_db.select(_db.appUsageSamples)
          ..where((s) =>
              s.packageName.equals(sample.packageName) &
              s.windowStartUtc.equals(windowStart))
          ..limit(1))
        .getSingleOrNull();

    if (existing == null) {
      await _db.into(_db.appUsageSamples).insert(
            AppUsageSamplesCompanion.insert(
              id: _uuid.v4(),
              packageName: sample.packageName,
              windowStartUtc: windowStart,
              foregroundSeconds: Value(sample.seconds),
            ),
          );
    } else if (existing.foregroundSeconds != sample.seconds) {
      await (_db.update(_db.appUsageSamples)
            ..where((s) => s.id.equals(existing.id)))
          .write(AppUsageSamplesCompanion(
        foregroundSeconds: Value(sample.seconds),
      ));
    }
  }

  Future<void> prune() {
    final cutoff = DateTime.now().toUtc().subtract(
          const Duration(days: usageRetentionDays),
        );
    return (_db.delete(_db.appUsageSamples)
          ..where((s) => s.windowStartUtc.isSmallerThanValue(cutoff)))
        .go();
  }

  /// Foreground seconds per package since local midnight.
  ///
  /// Deliberately not per-quota-window: the window boundary maths lives in
  /// Kotlin's `QuotaEngine`, and a second implementation here would be a second
  /// thing to keep correct across DST.
  Stream<Map<String, int>> watchTodaySeconds() {
    final now = DateTime.now();
    final midnightUtc = DateTime(now.year, now.month, now.day).toUtc();

    return (_db.select(_db.appUsageSamples)
          ..where((s) => s.windowStartUtc.isBiggerOrEqualValue(midnightUtc)))
        .watch()
        .map((rows) {
      final totals = <String, int>{};
      for (final row in rows) {
        totals[row.packageName] =
            (totals[row.packageName] ?? 0) + row.foregroundSeconds;
      }
      return totals;
    });
  }
}
