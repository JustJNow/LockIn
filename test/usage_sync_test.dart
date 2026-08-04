import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';
import 'package:buzzee/services/blocker/usage_sync.dart';

/// Stands in for the native store, so the drain path can be exercised without
/// a device. Returns whatever the test queued for `drainUsage`.
class _FakeNative {
  _FakeNative() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'drainUsage' => next,
        'syncRules' => null,
        _ => null,
      };
    });
  }

  static const _channel = MethodChannel('buzzee/blocker');

  final calls = <String>[];
  String next = '[]';

  void queue(List<Map<String, Object?>> samples) {
    next = '[${samples.map((s) => '{"packageName":"${s['packageName']}",'
        '"windowStartMillis":${s['windowStartMillis']},'
        '"seconds":${s['seconds']}}').join(',')}]';
  }

  void dispose() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late UsageSync sync;
  late _FakeNative native;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    sync = UsageSync(db);
    native = _FakeNative();
  });

  tearDown(() async {
    native.dispose();
    await db.close();
  });

  Future<List<AppUsageSample>> samples() => db.select(db.appUsageSamples).get();

  int hourMillis(DateTime local) =>
      DateTime(local.year, local.month, local.day, local.hour)
          .toUtc()
          .millisecondsSinceEpoch;

  test('a drained bucket becomes a row', () async {
    final hour = hourMillis(DateTime.now());
    native.queue([
      {'packageName': 'com.instagram.android', 'windowStartMillis': hour, 'seconds': 120},
    ]);

    await sync.drain();

    final rows = await samples();
    expect(rows, hasLength(1));
    expect(rows.single.packageName, 'com.instagram.android');
    expect(rows.single.foregroundSeconds, 120);
  });

  test('re-draining a live bucket updates its row instead of adding one',
      () async {
    // Native keeps the current window's counter when draining — clearing it
    // would hand back a fresh quota on every app open — so the same bucket
    // arrives again with a higher total and must overwrite.
    final hour = hourMillis(DateTime.now());

    native.queue([
      {'packageName': 'com.instagram.android', 'windowStartMillis': hour, 'seconds': 120},
    ]);
    await sync.drain();

    native.queue([
      {'packageName': 'com.instagram.android', 'windowStartMillis': hour, 'seconds': 300},
    ]);
    await sync.drain();

    final rows = await samples();
    expect(rows, hasLength(1), reason: 'upsert on (package, windowStart)');
    expect(rows.single.foregroundSeconds, 300, reason: 'overwritten, not summed');
  });

  test('different hours are separate rows', () async {
    final now = DateTime.now();
    final thisHour = hourMillis(now);
    final lastHour = hourMillis(now.subtract(const Duration(hours: 1)));

    native.queue([
      {'packageName': 'com.instagram.android', 'windowStartMillis': lastHour, 'seconds': 600},
      {'packageName': 'com.instagram.android', 'windowStartMillis': thisHour, 'seconds': 90},
    ]);
    await sync.drain();

    expect(await samples(), hasLength(2));
  });

  test('different packages in the same hour are separate rows', () async {
    final hour = hourMillis(DateTime.now());
    native.queue([
      {'packageName': 'com.instagram.android', 'windowStartMillis': hour, 'seconds': 60},
      {'packageName': 'com.android.chrome', 'windowStartMillis': hour, 'seconds': 30},
    ]);
    await sync.drain();

    expect(await samples(), hasLength(2));
  });

  test('draining nothing leaves the table alone', () async {
    native.queue([]);
    await sync.drain();
    expect(await samples(), isEmpty);
  });

  group('pruning', () {
    test('drops samples past the retention window but keeps recent ones',
        () async {
      final now = DateTime.now().toUtc();
      Future<void> insert(String id, DateTime when) =>
          db.into(db.appUsageSamples).insert(
                AppUsageSamplesCompanion.insert(
                  id: id,
                  packageName: 'com.instagram.android',
                  windowStartUtc: when,
                  foregroundSeconds: const Value(60),
                ),
              );

      await insert('old', now.subtract(const Duration(days: usageRetentionDays + 1)));
      await insert('edge', now.subtract(const Duration(days: usageRetentionDays - 1)));
      await insert('fresh', now.subtract(const Duration(hours: 1)));

      await sync.prune();

      final ids = (await samples()).map((s) => s.id).toSet();
      expect(ids, {'edge', 'fresh'});
    });
  });

  group('watchTodaySeconds', () {
    test('sums an app across the hours of today', () async {
      final now = DateTime.now();
      Future<void> insert(String id, DateTime localHour, int seconds) =>
          db.into(db.appUsageSamples).insert(
                AppUsageSamplesCompanion.insert(
                  id: id,
                  packageName: 'com.instagram.android',
                  windowStartUtc: DateTime.fromMillisecondsSinceEpoch(
                    hourMillis(localHour),
                    isUtc: true,
                  ),
                  foregroundSeconds: Value(seconds),
                ),
              );

      // Midday and one hour later, both safely inside today.
      final midday = DateTime(now.year, now.month, now.day, 12);
      await insert('a', midday, 300);
      await insert('b', midday.add(const Duration(hours: 1)), 200);

      final totals = await sync.watchTodaySeconds().first;
      expect(totals['com.instagram.android'], 500);
    });

    test('excludes yesterday', () async {
      final now = DateTime.now();
      final yesterdayMidday =
          DateTime(now.year, now.month, now.day, 12).subtract(const Duration(days: 1));

      await db.into(db.appUsageSamples).insert(
            AppUsageSamplesCompanion.insert(
              id: 'yesterday',
              packageName: 'com.instagram.android',
              windowStartUtc: DateTime.fromMillisecondsSinceEpoch(
                hourMillis(yesterdayMidday),
                isUtc: true,
              ),
              foregroundSeconds: const Value(3600),
            ),
          );

      final totals = await sync.watchTodaySeconds().first;
      expect(totals['com.instagram.android'], null);
    });
  });
}
