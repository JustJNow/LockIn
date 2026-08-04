import 'package:drift/drift.dart';

import '../data/database.dart';
import '../services/supabase/sync_model.dart';

/// A local row waiting to be pushed, with the watermark needed to clear it.
class DirtyRow {
  const DirtyRow({required this.id, required this.updatedAtSeconds, required this.payload});

  final String id;

  /// `updated_at` as Drift stores it, captured at selection time. The
  /// compare-and-swap in [clearDirty] hinges on this exact value.
  final int updatedAtSeconds;

  /// The row as Postgres wants it, `user_id` included.
  final Map<String, Object?> payload;
}

/// Every Drift read and write the Supabase layer performs.
///
/// Generic over [syncTables] rather than five hand-written pairs, so a new
/// column is one line in the spec instead of four edits across two directions.
class SupabaseSyncRepository {
  SupabaseSyncRepository(this._db);

  final AppDatabase _db;

  /// Drift's [TableInfo] for a spec, so raw statements still invalidate the
  /// right streams — otherwise a pull would land in the database without the
  /// UI ever noticing.
  TableInfo<Table, dynamic> _tableFor(SyncTableSpec spec) {
    return switch (spec.name) {
      'categories' => _db.categories,
      'todos' => _db.todos,
      'habits' => _db.habits,
      'habit_occurrences' => _db.habitOccurrences,
      'scheduled_blocks' => _db.scheduledBlocks,
      _ => throw ArgumentError('unknown sync table ${spec.name}'),
    };
  }

  // -- Push ------------------------------------------------------------------

  Future<List<DirtyRow>> dirtyRows(SyncTableSpec spec, String userId) async {
    final rows = await _db.customSelect(
      'SELECT * FROM ${spec.name} WHERE dirty = 1 ORDER BY updated_at',
      readsFrom: {_tableFor(spec)},
    ).get();

    return [
      for (final row in rows)
        DirtyRow(
          id: row.read<String>('id'),
          updatedAtSeconds: row.data['updated_at'] as int,
          payload: {
            for (final column in spec.columns)
              column.name:
                  localToRemoteValue(row.data[column.name], column.type),
            'user_id': userId,
          },
        ),
    ];
  }

  /// Clears `dirty` only if the row has not changed since it was selected.
  ///
  /// A compare-and-swap, not a plain update. If the user edited the row while
  /// the network call was in flight, `updated_at` has moved, the swap misses,
  /// and the row stays dirty for the next pass. Clearing unconditionally is
  /// exactly how that edit gets silently dropped.
  ///
  /// Returns true when the flag was actually cleared.
  Future<bool> clearDirty(
    SyncTableSpec spec,
    String id,
    int updatedAtSeconds,
  ) async {
    final affected = await _db.customUpdate(
      'UPDATE ${spec.name} SET dirty = 0 WHERE id = ? AND updated_at = ?',
      variables: [Variable<String>(id), Variable<int>(updatedAtSeconds)],
      updates: {_tableFor(spec)},
    );
    return affected > 0;
  }

  // -- Pull ------------------------------------------------------------------

  /// Applies a remote row under last-write-wins, returning true if it landed.
  Future<bool> applyRemote(
    SyncTableSpec spec,
    Map<String, dynamic> remote,
  ) async {
    final id = remote['id'] as String?;
    if (id == null) return false;

    final existing = await _db.customSelect(
      'SELECT updated_at FROM ${spec.name} WHERE id = ?',
      variables: [Variable<String>(id)],
    ).getSingleOrNull();

    final localUpdatedAt = existing == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            (existing.data['updated_at'] as int) * 1000,
            isUtc: true,
          );

    if (!shouldApplyRemote(
      localUpdatedAt: localUpdatedAt,
      remoteUpdatedAt: remoteUpdatedAt(remote),
    )) {
      return false;
    }

    await _db.customUpdate(
      upsertSql(spec),
      variables: upsertVariables(spec, remote),
      updates: {_tableFor(spec)},
    );
    return true;
  }

  /// Applies a whole page inside one transaction, so a mid-page failure cannot
  /// leave the watermark ahead of the data.
  Future<int> applyRemoteBatch(
    SyncTableSpec spec,
    List<Map<String, dynamic>> remoteRows,
  ) async {
    if (remoteRows.isEmpty) return 0;
    var applied = 0;
    await _db.transaction(() async {
      for (final remote in remoteRows) {
        if (await applyRemote(spec, remote)) applied++;
      }
    });
    return applied;
  }

  // -- Watermarks ------------------------------------------------------------

  String _watermarkKey(SyncTableSpec spec) => 'supabase_pulled_${spec.name}';

  Future<DateTime?> watermark(SyncTableSpec spec) async {
    final raw = await _db.readSetting(_watermarkKey(spec));
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setWatermark(SyncTableSpec spec, DateTime value) =>
      _db.writeSetting(_watermarkKey(spec), value.toUtc().toIso8601String());

  Future<void> clearWatermarks() async {
    for (final spec in syncTables) {
      await _db.deleteSetting(_watermarkKey(spec));
    }
  }

  // -- Pending ---------------------------------------------------------------

  Future<int> pendingCount() async {
    var total = 0;
    for (final spec in syncTables) {
      final row = await _db.customSelect(
        'SELECT COUNT(*) AS c FROM ${spec.name} WHERE dirty = 1',
      ).getSingle();
      total += row.data['c'] as int;
    }
    return total;
  }

  /// Live count of rows waiting to push, for the debounced pusher.
  Stream<int> watchPendingCount() {
    final union = syncTables
        .map((s) => 'SELECT COUNT(*) AS c FROM ${s.name} WHERE dirty = 1')
        .join(' UNION ALL ');

    return _db
        .customSelect(
          'SELECT SUM(c) AS total FROM ($union)',
          readsFrom: {for (final spec in syncTables) _tableFor(spec)},
        )
        .watchSingle()
        .map((row) => (row.data['total'] as int?) ?? 0);
  }

  /// Marks every local row dirty so a fresh account gets a full upload.
  ///
  /// Without this, signing in on a phone that already has data would push
  /// nothing — every row is clean from its last sync to a different account.
  Future<void> markEverythingDirty() async {
    await _db.transaction(() async {
      for (final spec in syncTables) {
        await _db.customUpdate(
          'UPDATE ${spec.name} SET dirty = 1',
          updates: {_tableFor(spec)},
        );
      }
    });
  }
}
