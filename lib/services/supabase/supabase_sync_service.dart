import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/database.dart';
import '../../repositories/supabase_sync_repository.dart';
import 'supabase_auth_service.dart';
import 'sync_model.dart';

const _kAccountId = 'supabase_account_id';

/// Local writes settle before a push. Also keeps a write from landing in the
/// same second as the compare-and-swap that clears it — `updated_at` has
/// one-second resolution.
const _pushDebounce = Duration(seconds: 2);

/// Rows per pull page.
const _pageSize = 500;

class SupabaseSyncStatus {
  const SupabaseSyncStatus({
    this.syncing = false,
    this.lastSyncedAt,
    this.lastError,
  });

  final bool syncing;
  final DateTime? lastSyncedAt;
  final String? lastError;
}

/// Two-way sync between Drift and Supabase.
///
/// Best-effort by design, like the Google layer: a failure logs, leaves the
/// watermarks untouched and retries. Nothing user-facing ever blocks on it, and
/// with no credentials or no session the app behaves exactly as it does today.
class SupabaseSyncService {
  SupabaseSyncService({
    required AppDatabase database,
    required SupabaseSyncRepository repository,
    required SupabaseAuthService auth,
  })  : _db = database,
        _repo = repository,
        _auth = auth;

  final AppDatabase _db;
  final SupabaseSyncRepository _repo;
  final SupabaseAuthService _auth;

  final _statusController = StreamController<SupabaseSyncStatus>.broadcast();
  SupabaseSyncStatus _status = const SupabaseSyncStatus();

  StreamSubscription<int>? _pendingSubscription;
  StreamSubscription<SupabaseAccountState>? _authSubscription;
  Timer? _debounce;
  bool _running = false;
  bool _rerunRequested = false;

  SupabaseSyncStatus get status => _status;
  Stream<SupabaseSyncStatus> get statusChanges => _statusController.stream;

  Future<void> start() async {
    if (!_auth.isConfigured) return;

    final stored = await _db.readSetting(_kLastSyncedAt);
    if (stored != null) _emit(lastSyncedAt: DateTime.tryParse(stored));

    _authSubscription ??= _auth.stateChanges.listen((state) {
      if (state.signedIn) unawaited(_onSignedIn(state.userId!));
    });

    _pendingSubscription ??= _repo.watchPendingCount().listen((pending) {
      if (pending == 0) return;
      _debounce?.cancel();
      _debounce = Timer(_pushDebounce, () => unawaited(_pushOnly()));
    });

    if (_auth.state.signedIn) await syncNow();
  }

  static const _kLastSyncedAt = 'supabase_last_synced_at';

  /// Pull then push. Used on launch, after sign-in, and by "Sync now".
  Future<void> syncNow() async {
    if (_running) {
      _rerunRequested = true;
      return;
    }
    if (!_auth.state.signedIn) return;

    _running = true;
    _emit(syncing: true, clearError: true);
    try {
      await _pull();
      await _push();
      final now = DateTime.now();
      await _db.writeSetting(_kLastSyncedAt, now.toIso8601String());
      _emit(syncing: false, lastSyncedAt: now, clearError: true);
    } catch (e) {
      _emit(syncing: false, error: _describe(e));
    } finally {
      _running = false;
      if (_rerunRequested) {
        _rerunRequested = false;
        unawaited(syncNow());
      }
    }
  }

  /// A different account cannot see the previous one's rows, and its watermarks
  /// would skip everything. Reset and re-upload everything we hold.
  Future<void> _onSignedIn(String userId) async {
    final previous = await _db.readSetting(_kAccountId);
    if (previous != userId) {
      await _repo.clearWatermarks();
      await _repo.markEverythingDirty();
      await _db.writeSetting(_kAccountId, userId);
    }
    await syncNow();
  }

  // -- Pull ------------------------------------------------------------------

  Future<void> _pull() async {
    final client = Supabase.instance.client;

    // FK order: a todo cannot land before the category it points at, because
    // PRAGMA foreign_keys is on locally.
    for (final spec in syncTables) {
      final since = await _repo.watermark(spec);
      var cursor = since;

      while (true) {
        var query = client.from(spec.name).select();
        if (cursor != null) {
          query = query.gt('updated_at', cursor.toIso8601String());
        }
        final rows = await query
            .order('updated_at', ascending: true)
            .limit(_pageSize);

        final page = (rows as List).cast<Map<String, dynamic>>();
        if (page.isEmpty) break;

        await _repo.applyRemoteBatch(spec, page);

        final newest = remoteUpdatedAt(page.last);
        // Only advance once the page is committed, so a crash re-fetches it
        // rather than skipping it.
        await _repo.setWatermark(spec, newest);

        if (page.length < _pageSize) break;
        if (cursor != null && !newest.isAfter(cursor)) break; // no progress
        cursor = newest;
      }
    }
  }

  // -- Push ------------------------------------------------------------------

  Future<void> _push() async {
    final userId = _auth.userId;
    if (userId == null) return;
    final client = Supabase.instance.client;

    for (final spec in syncTables) {
      final rows = await _repo.dirtyRows(spec, userId);
      if (rows.isEmpty) continue;

      // Upserted one at a time so a single rejected row cannot block the rest,
      // and so each dirty flag is cleared against its own watermark.
      for (final row in rows) {
        await client.from(spec.name).upsert(row.payload, onConflict: 'id');
        await _repo.clearDirty(spec, row.id, row.updatedAtSeconds);
      }
    }
  }

  Future<void> _pushOnly() async {
    if (_running || !_auth.state.signedIn) return;
    _running = true;
    try {
      await _push();
      _emit(clearError: true);
    } catch (e) {
      _emit(error: _describe(e));
    } finally {
      _running = false;
    }
  }

  // -- Plumbing --------------------------------------------------------------

  String _describe(Object error) {
    if (error is PostgrestException) {
      return switch (error.code) {
        '42501' => 'Supabase rejected the write. Check the RLS policies from '
            'supabase/schema.sql are applied.',
        '42P01' => 'A table is missing. Run supabase/schema.sql in the SQL '
            'editor.',
        _ => error.message,
      };
    }
    if (error is AuthException) return error.message;
    return 'Sync failed: $error';
  }

  void _emit({
    bool? syncing,
    DateTime? lastSyncedAt,
    String? error,
    bool clearError = false,
  }) {
    _status = SupabaseSyncStatus(
      syncing: syncing ?? _status.syncing,
      lastSyncedAt: lastSyncedAt ?? _status.lastSyncedAt,
      lastError: clearError ? null : (error ?? _status.lastError),
    );
    if (!_statusController.isClosed) _statusController.add(_status);
  }

  Future<void> dispose() async {
    _debounce?.cancel();
    await _pendingSubscription?.cancel();
    await _authSubscription?.cancel();
    await _statusController.close();
  }
}
