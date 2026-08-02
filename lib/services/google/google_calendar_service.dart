import 'package:googleapis/calendar/v3.dart' as gcal;
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;

/// Raised when Google invalidates a stored `syncToken` (HTTP 410). The caller
/// must drop the token and run a full sync.
class GoogleSyncTokenExpired implements Exception {
  const GoogleSyncTokenExpired();

  @override
  String toString() => 'Google sync token expired; a full resync is required.';
}

/// One page of an `events.list` call.
class EventPage {
  const EventPage({
    required this.events,
    required this.nextPageToken,
    required this.nextSyncToken,
    required this.timeZone,
  });

  final List<gcal.Event> events;
  final String? nextPageToken;

  /// Only present on the final page of a listing.
  final String? nextSyncToken;

  /// The calendar's IANA timezone, which `events.list` returns for free.
  ///
  /// Taken from here rather than `calendars.get`, which needs a
  /// `calendar.calendars` scope this app deliberately does not request — asking
  /// for it would mean requesting read/write over the user's whole calendar
  /// list just to learn one string.
  final String? timeZone;
}

/// Thin wrapper over the Calendar REST API.
///
/// Deliberately has no Drift access and holds no sync state — it translates
/// calls and nothing more, which keeps [GoogleSyncService] the only place
/// where "what should the database look like" is decided.
class GoogleCalendarService {
  GoogleCalendarService(AuthClient client) : _api = gcal.CalendarApi(client);

  final gcal.CalendarApi _api;

  /// Full listing over a bounded window. Used for the first sync and whenever
  /// a sync token has expired.
  Future<EventPage> listWindow({
    required String calendarId,
    required DateTime timeMin,
    required DateTime timeMax,
    String? pageToken,
  }) {
    return _list(
      calendarId: calendarId,
      timeMin: timeMin.toUtc(),
      timeMax: timeMax.toUtc(),
      showDeleted: true,
      pageToken: pageToken,
    );
  }

  /// Incremental listing. `timeMin`/`timeMax` are not permitted alongside a
  /// sync token, so the caller filters the results to its window.
  Future<EventPage> listChanges({
    required String calendarId,
    required String syncToken,
    String? pageToken,
  }) {
    return _list(
      calendarId: calendarId,
      syncToken: syncToken,
      pageToken: pageToken,
    );
  }

  Future<EventPage> _list({
    required String calendarId,
    DateTime? timeMin,
    DateTime? timeMax,
    String? syncToken,
    bool? showDeleted,
    String? pageToken,
  }) async {
    try {
      final events = await _api.events.list(
        calendarId,
        // Expands recurring events into concrete instances, which is what the
        // grid needs. Our own events come back too — the caller filters them.
        singleEvents: true,
        maxResults: 250,
        timeMin: timeMin,
        timeMax: timeMax,
        syncToken: syncToken,
        showDeleted: showDeleted,
        pageToken: pageToken,
      );
      return EventPage(
        events: events.items ?? const [],
        nextPageToken: events.nextPageToken,
        nextSyncToken: events.nextSyncToken,
        timeZone: events.timeZone,
      );
    } on gcal.DetailedApiRequestError catch (e) {
      if (e.status == 410) throw const GoogleSyncTokenExpired();
      rethrow;
    }
  }

  Future<gcal.Event> insert(String calendarId, gcal.Event event) =>
      _api.events.insert(event, calendarId);

  Future<gcal.Event> patch(
    String calendarId,
    String eventId,
    gcal.Event patch,
  ) =>
      _api.events.patch(patch, calendarId, eventId);

  /// Deletes an event, treating "already gone" as success — the desired end
  /// state is the same, and a 404/410 here would otherwise wedge the pusher
  /// into retrying forever.
  Future<void> delete(String calendarId, String eventId) async {
    try {
      await _api.events.delete(calendarId, eventId);
    } on gcal.DetailedApiRequestError catch (e) {
      if (e.status == 404 || e.status == 410) return;
      rethrow;
    }
  }

  /// The concrete instances of a recurring event within a window — how a single
  /// occurrence of a habit is moved or cancelled without touching the series.
  Future<List<gcal.Event>> instances({
    required String calendarId,
    required String recurringEventId,
    required DateTime timeMin,
    required DateTime timeMax,
  }) async {
    try {
      final result = await _api.events.instances(
        calendarId,
        recurringEventId,
        timeMin: timeMin.toUtc(),
        timeMax: timeMax.toUtc(),
        showDeleted: false,
      );
      return result.items ?? const [];
    } on gcal.DetailedApiRequestError catch (e) {
      // The master is gone; the caller will recreate it on the next push.
      if (e.status == 404 || e.status == 410) return const [];
      rethrow;
    }
  }
}
