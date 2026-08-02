import 'dart:async';

import 'package:googleapis/calendar/v3.dart' as gcal;

import '../../data/database.dart';
import '../../repositories/google_sync_repository.dart';
import '../../utils/local_date.dart';
import 'google_auth_service.dart';
import 'google_calendar_service.dart';
import 'google_event_mapper.dart';

/// `local_settings` keys owned by this service.
const _kSyncToken = 'google_sync_token';
const _kCalendarId = 'google_calendar_id';
const _kTimeZone = 'google_calendar_timezone';
const _kLastSyncedAt = 'google_last_synced_at';
const _kAccountEmail = 'google_account_email';

/// How far back and forward a full sync mirrors events.
const _pullPastDays = 7;
const _pullFutureDays = 60;

/// Local writes settle before a push fires. Long enough that a burst of drags
/// coalesces into one pass, and — because the push watermark has one-second
/// resolution — long enough that a write can never land in the same second as
/// the push that clears it.
const _pushDebounce = Duration(seconds: 2);

class GoogleSyncStatus {
  const GoogleSyncStatus({
    this.syncing = false,
    this.lastSyncedAt,
    this.lastError,
  });

  final bool syncing;
  final DateTime? lastSyncedAt;
  final String? lastError;
}

/// Two-way Google Calendar sync, and the only place that reconciles the local
/// database with a remote calendar.
///
/// Everything here is best-effort by design. The app is local-first: a failed
/// pull or push logs, leaves the sync token and watermarks untouched, and gets
/// retried. Nothing user-facing blocks on the network.
class GoogleSyncService {
  GoogleSyncService({
    required AppDatabase database,
    required GoogleSyncRepository repository,
    required GoogleAuthService auth,
  })  : _db = database,
        _repo = repository,
        _auth = auth;

  final AppDatabase _db;
  final GoogleSyncRepository _repo;
  final GoogleAuthService _auth;

  final _statusController = StreamController<GoogleSyncStatus>.broadcast();
  GoogleSyncStatus _status = const GoogleSyncStatus();

  StreamSubscription<int>? _pendingSubscription;
  StreamSubscription<GoogleAccountState>? _authSubscription;
  Timer? _debounce;
  bool _running = false;
  bool _rerunRequested = false;

  GoogleSyncStatus get status => _status;
  Stream<GoogleSyncStatus> get statusChanges => _statusController.stream;

  /// Begins background syncing. Safe to call unconditionally — with no
  /// credentials or no signed-in account it wires up nothing.
  Future<void> start() async {
    if (!_auth.isConfigured) return;

    final stored = await _db.readSetting(_kLastSyncedAt);
    if (stored != null) {
      _emit(lastSyncedAt: DateTime.tryParse(stored));
    }

    _authSubscription ??= _auth.stateChanges.listen((state) {
      if (state.authorized) {
        unawaited(_onAccountConnected(state.email));
      }
    });

    // Any local write flips this count; the debounce collapses a burst of
    // drags into a single push.
    _pendingSubscription ??= _repo.watchPendingCount().listen((pending) {
      if (pending == 0) return;
      _debounce?.cancel();
      _debounce = Timer(_pushDebounce, () => unawaited(_push()));
    });

    if (_auth.state.authorized) await syncNow();
  }

  /// Pull then push, surfacing failures on [statusChanges] rather than
  /// throwing. Used on launch, by the refresh button, and after connecting.
  Future<void> syncNow() async {
    if (_running) {
      _rerunRequested = true;
      return;
    }
    _running = true;
    _emit(syncing: true, clearError: true);

    try {
      await _pull();
      await _pushInner();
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

  Future<void> _onAccountConnected(String? email) async {
    final previous = await _db.readSetting(_kAccountEmail);
    if (previous != null && previous != email) {
      // A different account cannot see the old account's events; patching
      // their ids would 404 forever. Start clean.
      await _repo.resetGoogleState();
      await _db.deleteSetting(_kSyncToken);
    }
    if (email != null) await _db.writeSetting(_kAccountEmail, email);
  }

  // -- Pull --------------------------------------------------------------

  Future<void> _pull() async {
    await _withApi((api, calendarId) async {
      final owned = await _repo.ownedGoogleEventIds();
      final syncToken = await _db.readSetting(_kSyncToken);

      String? nextSyncToken;
      try {
        nextSyncToken = syncToken == null
            ? await _pullFull(api, calendarId, owned)
            : await _pullIncremental(api, calendarId, owned, syncToken);
      } on GoogleSyncTokenExpired {
        // Google expires tokens after ~a week of inactivity, or on calendar
        // changes it can't express incrementally. Drop it and start over.
        await _db.deleteSetting(_kSyncToken);
        nextSyncToken = await _pullFull(api, calendarId, owned);
      }

      if (nextSyncToken != null) {
        await _db.writeSetting(_kSyncToken, nextSyncToken);
      }
    });
  }

  Future<String?> _pullFull(
    GoogleCalendarService api,
    String calendarId,
    Set<String> owned,
  ) async {
    final now = DateTime.now();
    final timeMin = now.subtract(const Duration(days: _pullPastDays));
    final timeMax = now.add(const Duration(days: _pullFutureDays));

    String? pageToken;
    String? syncToken;
    do {
      final page = await api.listWindow(
        calendarId: calendarId,
        timeMin: timeMin,
        timeMax: timeMax,
        pageToken: pageToken,
      );
      await _applyPage(page.events, calendarId, owned);
      await _rememberTimeZone(page.timeZone);
      pageToken = page.nextPageToken;
      syncToken = page.nextSyncToken ?? syncToken;
    } while (pageToken != null);

    return syncToken;
  }

  Future<String?> _pullIncremental(
    GoogleCalendarService api,
    String calendarId,
    Set<String> owned,
    String syncToken,
  ) async {
    // A sync token cannot be combined with timeMin/timeMax, so Google may hand
    // back changes far outside the window the grid cares about. Filtering here
    // keeps the mirror the same size it would be after a full sync.
    final now = DateTime.now();
    final windowStart = now.subtract(const Duration(days: _pullPastDays));
    final windowEnd = now.add(const Duration(days: _pullFutureDays));

    String? pageToken;
    String? nextToken;
    do {
      final page = await api.listChanges(
        calendarId: calendarId,
        syncToken: syncToken,
        pageToken: pageToken,
      );
      await _applyPage(
        page.events,
        calendarId,
        owned,
        windowStart: windowStart,
        windowEnd: windowEnd,
      );
      await _rememberTimeZone(page.timeZone);
      pageToken = page.nextPageToken;
      nextToken = page.nextSyncToken ?? nextToken;
    } while (pageToken != null);

    return nextToken;
  }

  Future<void> _rememberTimeZone(String? timeZone) async {
    if (timeZone == null || timeZone.isEmpty) return;
    if (await _db.readSetting(_kTimeZone) == timeZone) return;
    await _db.writeSetting(_kTimeZone, timeZone);
  }

  Future<void> _applyPage(
    List<gcal.Event> events,
    String calendarId,
    Set<String> owned, {
    DateTime? windowStart,
    DateTime? windowEnd,
  }) async {
    for (final event in events) {
      // Our own pushes come back on every pull, and a habit's recurring master
      // comes back expanded into instances. Importing either would duplicate
      // the local block it was created from.
      if (isLocallyOwned(event, owned)) continue;

      switch (mapGoogleEvent(event, calendarId)) {
        case MappedEventDeleted(:final eventId):
          await _repo.tombstoneGoogleEvent(eventId);
        case MappedEventUpsert(:final eventId, :final rows):
          final kept = windowStart == null || windowEnd == null
              ? rows
              : [
                  for (final r in rows)
                    if (r.startUtc.isBefore(windowEnd) &&
                        r.endUtc.isAfter(windowStart))
                      r,
                ];
          if (kept.isEmpty) {
            await _repo.tombstoneGoogleEvent(eventId);
          } else {
            await _repo.applyPulledEvent(eventId, kept);
          }
        case MappedEventIgnored():
          continue;
      }
    }
  }

  // -- Push --------------------------------------------------------------

  Future<void> _push() async {
    if (_running) {
      _rerunRequested = true;
      return;
    }
    _running = true;
    try {
      await _pushInner();
      _emit(clearError: true);
    } catch (e) {
      _emit(error: _describe(e));
    } finally {
      _running = false;
    }
  }

  Future<void> _pushInner() async {
    await _withApi((api, calendarId) async {
      final timeZone = await _db.readSetting(_kTimeZone);
      // Habits first: an occurrence can only become an instance exception once
      // its recurring master exists.
      for (final pending in await _repo.pendingHabits()) {
        await _pushHabit(api, calendarId, timeZone, pending);
      }
      for (final block in await _repo.pendingBlocks()) {
        await _pushBlock(api, calendarId, timeZone, block);
      }
    });
  }

  Future<void> _pushHabit(
    GoogleCalendarService api,
    String calendarId,
    String? timeZone,
    PendingHabit pending,
  ) async {
    final habit = pending.habit;
    final watermark = habit.updatedAt;
    final existingId = habit.googleEventId;

    // A habit only earns a recurring event once it has a time to recur at.
    final shouldExist = habit.deletedAt == null &&
        habit.active &&
        habit.defaultTimeMinutes != null &&
        pending.firstOccurrenceDate != null;

    if (!shouldExist) {
      if (existingId != null) {
        await api.delete(calendarId, existingId);
      }
      await _repo.markHabitSynced(habit.id, watermark, clearEvent: true);
      return;
    }

    final start =
        localDateAt(pending.firstOccurrenceDate!, habit.defaultTimeMinutes!);
    final end = start.add(Duration(minutes: habit.durationMinutes));

    final event = gcal.Event()
      ..summary = habit.title
      ..start = _localEventTime(start, timeZone)
      ..end = _localEventTime(end, timeZone)
      ..recurrence = ['RRULE:${habit.rrule}'];

    if (existingId == null) {
      final created = await api.insert(calendarId, event);
      await _repo.markHabitSynced(
        habit.id,
        watermark,
        googleEventId: created.id,
        googleCalendarId: calendarId,
      );
    } else {
      await api.patch(calendarId, existingId, event);
      await _repo.markHabitSynced(habit.id, watermark,
          googleCalendarId: calendarId);
    }
  }

  Future<void> _pushBlock(
    GoogleCalendarService api,
    String calendarId,
    String? timeZone,
    ScheduledBlock block,
  ) async {
    final watermark = block.updatedAt;
    final occurrenceId = block.habitOccurrenceId;

    // A habit occurrence whose habit has a recurring master is represented by
    // an instance of that series, not by an event of its own.
    if (occurrenceId != null) {
      final habit = await _repo.habitForOccurrence(occurrenceId);
      final masterId = habit?.googleEventId;
      if (habit != null && masterId != null) {
        await _pushHabitInstance(
          api: api,
          calendarId: calendarId,
          timeZone: timeZone,
          block: block,
          habit: habit,
          masterId: masterId,
          occurrenceId: occurrenceId,
        );
        return;
      }
    }

    await _pushStandaloneBlock(api, calendarId, timeZone, block, watermark);
  }

  Future<void> _pushStandaloneBlock(
    GoogleCalendarService api,
    String calendarId,
    String? timeZone,
    ScheduledBlock block,
    DateTime watermark,
  ) async {
    final existingId = block.googleEventId;

    if (block.deletedAt != null) {
      if (existingId != null) {
        await api.delete(calendarId, existingId);
        await _repo.clearBlockGoogleEvent(block.id, watermark);
      } else {
        await _repo.markBlockSynced(block.id, watermark);
      }
      return;
    }

    final event = gcal.Event()
      ..summary = block.title
      ..start = _localEventTime(block.startUtc.toLocal(), timeZone)
      ..end = _localEventTime(block.endUtc.toLocal(), timeZone);

    if (existingId == null) {
      final created = await api.insert(calendarId, event);
      await _repo.markBlockSynced(
        block.id,
        watermark,
        googleEventId: created.id,
        googleCalendarId: calendarId,
      );
    } else {
      await api.patch(calendarId, existingId, event);
      await _repo.markBlockSynced(block.id, watermark,
          googleCalendarId: calendarId);
    }
  }

  /// Reconciles one occurrence against its habit's recurring series.
  ///
  /// Moving or skipping a single occurrence must not disturb the other weeks,
  /// so the matching instance is patched or cancelled rather than the master.
  /// An occurrence still sitting at the series' own time needs no exception at
  /// all — the master already renders it.
  Future<void> _pushHabitInstance({
    required GoogleCalendarService api,
    required String calendarId,
    required String? timeZone,
    required ScheduledBlock block,
    required Habit habit,
    required String masterId,
    required String occurrenceId,
  }) async {
    final watermark = block.updatedAt;
    final occurrence = await _repo.occurrence(occurrenceId);
    if (occurrence == null) {
      await _repo.markBlockSynced(block.id, watermark);
      return;
    }

    final defaultStart =
        localDateAt(occurrence.occurrenceDate, habit.defaultTimeMinutes ?? 0);
    final startLocal = block.startUtc.toLocal();
    final endLocal = block.endUtc.toLocal();

    final removed = block.deletedAt != null ||
        occurrence.status == OccurrenceStatus.skipped;
    final moved = !startLocal.isAtSameMomentAs(defaultStart) ||
        endLocal.difference(startLocal).inMinutes != habit.durationMinutes;

    if (!removed && !moved) {
      // The series already covers it; no exception needed.
      await _repo.markBlockSynced(block.id, watermark);
      return;
    }

    // Locate the instance by the day it falls on. `originalStartTime` is what
    // identifies an instance, so search the occurrence's own day rather than
    // where the user may have dragged it to.
    final dayStart = localDateAt(occurrence.occurrenceDate, 0);
    final instances = await api.instances(
      calendarId: calendarId,
      recurringEventId: masterId,
      timeMin: dayStart,
      timeMax: DateTime(dayStart.year, dayStart.month, dayStart.day + 1),
    );
    if (instances.isEmpty) {
      await _repo.markBlockSynced(block.id, watermark);
      return;
    }
    final instanceId = instances.first.id;
    if (instanceId == null) {
      await _repo.markBlockSynced(block.id, watermark);
      return;
    }

    if (removed) {
      await api.patch(
        calendarId,
        instanceId,
        gcal.Event()..status = 'cancelled',
      );
    } else {
      await api.patch(
        calendarId,
        instanceId,
        gcal.Event()
          ..summary = block.title
          ..start = _localEventTime(startLocal, timeZone)
          ..end = _localEventTime(endLocal, timeZone),
      );
    }
    await _repo.markBlockSynced(block.id, watermark);
  }

  // -- Plumbing ----------------------------------------------------------

  /// Runs [action] with an authenticated API client, or does nothing when the
  /// account is not connected. Always closes the client.
  Future<void> _withApi(
    Future<void> Function(GoogleCalendarService api, String calendarId) action,
  ) async {
    final client = await _auth.authClient();
    if (client == null) return;

    try {
      final calendarId = await _db.readSetting(_kCalendarId) ?? 'primary';
      await action(GoogleCalendarService(client), calendarId);
    } finally {
      client.close();
    }
  }

  /// Attaches the calendar's IANA zone to a write, so a recurring event's RRULE
  /// is expanded in a real timezone. Without it Google expands in UTC and an
  /// 08:00 habit slides an hour when the clocks change.
  ///
  /// The zone is captured during the pull ([_rememberTimeZone]) rather than
  /// fetched, and `syncNow` always pulls before it pushes. Null on the very
  /// first push if a pull has never succeeded — Google then falls back to the
  /// calendar default, which is the same value.
  gcal.EventDateTime _localEventTime(DateTime local, String? timeZone) {
    return gcal.EventDateTime()
      ..dateTime = local.toUtc()
      ..timeZone = timeZone;
  }

  String _describe(Object error) {
    if (error is gcal.DetailedApiRequestError) {
      return switch (error.status) {
        401 || 403 => 'Google denied the request. Reconnect the account.',
        404 => 'That calendar could not be found.',
        429 => 'Google rate-limited the sync. It will retry.',
        _ => error.message ?? 'Google returned an error.',
      };
    }
    return 'Sync failed: $error';
  }

  void _emit({
    bool? syncing,
    DateTime? lastSyncedAt,
    String? error,
    bool clearError = false,
  }) {
    _status = GoogleSyncStatus(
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
