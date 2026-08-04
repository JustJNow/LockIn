import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/services/supabase/sync_model.dart';

void main() {
  final t0 = DateTime.utc(2026, 8, 2, 12);
  final t1 = DateTime.utc(2026, 8, 2, 13);

  group('shouldApplyRemote', () {
    test('a row we have never seen is always applied', () {
      expect(
        shouldApplyRemote(localUpdatedAt: null, remoteUpdatedAt: t0),
        isTrue,
      );
    });

    test('a newer remote row wins', () {
      expect(
        shouldApplyRemote(localUpdatedAt: t0, remoteUpdatedAt: t1),
        isTrue,
      );
    });

    test('a newer local row is kept', () {
      expect(
        shouldApplyRemote(localUpdatedAt: t1, remoteUpdatedAt: t0),
        isFalse,
      );
    });

    test('equal timestamps do not thrash', () {
      // Almost always the same row echoing back. Rewriting it would churn
      // every Drift stream watching the table on every single sync.
      expect(
        shouldApplyRemote(localUpdatedAt: t0, remoteUpdatedAt: t0),
        isFalse,
      );
    });
  });

  group('value conversion', () {
    test('booleans survive the round trip', () {
      // Drift stores 0/1; Postgres wants true/false.
      expect(localToRemoteValue(1, SyncColumnType.boolean), true);
      expect(localToRemoteValue(0, SyncColumnType.boolean), false);
      expect(remoteToLocalValue(true, SyncColumnType.boolean), 1);
      expect(remoteToLocalValue(false, SyncColumnType.boolean), 0);
    });

    test('timestamps survive the round trip', () {
      // Drift stores unix seconds; Postgres wants ISO-8601.
      final seconds = t0.millisecondsSinceEpoch ~/ 1000;
      final remote = localToRemoteValue(seconds, SyncColumnType.timestamp);

      expect(remote, isA<String>());
      expect(DateTime.parse(remote! as String).toUtc(), t0);
      expect(remoteToLocalValue(remote, SyncColumnType.timestamp), seconds);
    });

    test('a timestamp in another offset is normalised to the same instant', () {
      final asOffset = '2026-08-02T14:00:00+02:00';
      expect(
        remoteToLocalValue(asOffset, SyncColumnType.timestamp),
        DateTime.utc(2026, 8, 2, 12).millisecondsSinceEpoch ~/ 1000,
      );
    });

    test('nulls stay null in both directions', () {
      for (final type in SyncColumnType.values) {
        expect(localToRemoteValue(null, type), null);
        expect(remoteToLocalValue(null, type), null);
      }
    });

    test('local_date stays a plain string', () {
      // The invariant: these must never pass through a timezone conversion.
      expect(
        localToRemoteValue('2026-08-02', SyncColumnType.text),
        '2026-08-02',
      );
      expect(
        remoteToLocalValue('2026-08-02', SyncColumnType.text),
        '2026-08-02',
      );
    });
  });

  group('table specs', () {
    test('are ordered so foreign keys resolve', () {
      final order = [for (final s in syncTables) s.name];
      expect(order, [
        'categories',
        'todos',
        'habits',
        'habit_occurrences',
        'scheduled_blocks',
      ]);
      expect(
        order.indexOf('categories') < order.indexOf('todos'),
        isTrue,
        reason: 'PRAGMA foreign_keys is on; a todo cannot precede its category',
      );
      expect(
        order.indexOf('habit_occurrences') < order.indexOf('scheduled_blocks'),
        isTrue,
      );
    });

    test('never carry device-local sync bookkeeping', () {
      // dirty and google_synced_at describe *this* device's progress.
      // Replicating them would tell another device work it has never done is
      // already finished.
      for (final spec in syncTables) {
        expect(spec.columnNames, isNot(contains('dirty')),
            reason: '${spec.name} must not sync `dirty`');
        expect(spec.columnNames, isNot(contains('google_synced_at')),
            reason: '${spec.name} must not sync `google_synced_at`');
      }
    });

    test('every table carries id, updated_at and deleted_at', () {
      for (final spec in syncTables) {
        expect(spec.columnNames, contains('id'));
        expect(spec.columnNames, contains('updated_at'),
            reason: 'last-write-wins needs it');
        expect(spec.columnNames, contains('deleted_at'),
            reason: 'tombstones must propagate');
      }
    });

    test('upsert SQL forces dirty to 0', () {
      // A pulled row must land clean, or the pusher sends it straight back and
      // the two devices ping-pong forever.
      final sql = upsertSql(syncTables.first);
      expect(sql, contains('ON CONFLICT(id) DO UPDATE'));
      expect(sql, contains('dirty = 0'));
      expect(sql, isNot(contains('id = excluded.id')));
    });
  });
}
