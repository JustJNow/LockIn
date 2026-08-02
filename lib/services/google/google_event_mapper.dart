import 'package:googleapis/calendar/v3.dart' as gcal;

import '../../utils/local_date.dart';

/// A Google event spanning more days than this is dropped rather than expanded.
///
/// Guards against a decade-long "all day" event turning into thousands of rows.
/// Comfortably wider than the pull window, so nothing real is lost.
const int maxEventSpanDays = 120;

/// One `scheduled_blocks` row's worth of data, derived from a Google event.
///
/// Plain data rather than a Drift companion so the mapping can be unit-tested
/// without a database.
class GoogleBlockRow {
  const GoogleBlockRow({
    required this.googleEventId,
    required this.googleCalendarId,
    required this.title,
    required this.startUtc,
    required this.endUtc,
    required this.localDate,
    required this.isAllDay,
  });

  final String googleEventId;
  final String googleCalendarId;
  final String title;
  final DateTime startUtc;
  final DateTime endUtc;

  /// The day this row renders on. A multi-day event yields one row per day, all
  /// sharing [googleEventId] — so rows are keyed on the pair, never the id.
  final String localDate;

  final bool isAllDay;

  @override
  bool operator ==(Object other) =>
      other is GoogleBlockRow &&
      other.googleEventId == googleEventId &&
      other.googleCalendarId == googleCalendarId &&
      other.title == title &&
      other.startUtc.isAtSameMomentAs(startUtc) &&
      other.endUtc.isAtSameMomentAs(endUtc) &&
      other.localDate == localDate &&
      other.isAllDay == isAllDay;

  @override
  int get hashCode => Object.hash(googleEventId, localDate, isAllDay);

  @override
  String toString() =>
      'GoogleBlockRow($googleEventId @ $localDate, allDay: $isAllDay, '
      '$startUtc -> $endUtc)';
}

/// Outcome of mapping one Google event.
sealed class MappedEvent {
  const MappedEvent();
}

/// The event should exist locally as [rows].
class MappedEventUpsert extends MappedEvent {
  const MappedEventUpsert(this.eventId, this.rows);

  final String eventId;
  final List<GoogleBlockRow> rows;
}

/// The event was deleted or declined upstream; tombstone anything local.
class MappedEventDeleted extends MappedEvent {
  const MappedEventDeleted(this.eventId);

  final String eventId;
}

/// Nothing usable — no id, no start, a zero-length span, absurdly long.
class MappedEventIgnored extends MappedEvent {
  const MappedEventIgnored(this.reason);

  final String reason;
}

/// Converts one Google event into the block rows that mirror it.
///
/// Every event, timed or all-day, is split into one row per local day it
/// touches, each clamped to that day's bounds. Two reasons:
///
/// - The grid renders a single day, and `local_date` is what it queries. An
///   event running 22:00 Monday to 02:00 Tuesday has to exist on both days or
///   Tuesday morning looks free when it isn't.
/// - It gives all-day and timed events one code path, and the day-boundary
///   clamp keeps the `end_utc > start_utc` CHECK satisfied.
MappedEvent mapGoogleEvent(gcal.Event event, String calendarId) {
  final eventId = event.id;
  if (eventId == null || eventId.isEmpty) {
    return const MappedEventIgnored('event has no id');
  }
  if (event.status == 'cancelled') return MappedEventDeleted(eventId);

  final start = event.start;
  final end = event.end;
  if (start == null) return const MappedEventIgnored('event has no start');

  final isAllDay = start.dateTime == null && start.date != null;

  final DateTime startLocal;
  DateTime endLocal;

  if (isAllDay) {
    startLocal = _midnight(start.date!);
    // Google's all-day end date is exclusive; a one-day event ends the next
    // morning. A missing or non-advancing end means a single day.
    final rawEnd = end?.date;
    endLocal = rawEnd == null ? _nextDay(startLocal) : _midnight(rawEnd);
    if (!endLocal.isAfter(startLocal)) endLocal = _nextDay(startLocal);
  } else {
    final rawStart = start.dateTime;
    if (rawStart == null) return const MappedEventIgnored('event has no start');
    startLocal = rawStart.toLocal();

    final rawEnd = end?.dateTime;
    if (rawEnd == null) {
      // endTimeUnspecified. Inventing a duration would draw a block the user
      // never scheduled, so skip it rather than guess.
      return const MappedEventIgnored('timed event has no end');
    }
    endLocal = rawEnd.toLocal();
    if (!endLocal.isAfter(startLocal)) {
      return const MappedEventIgnored('event ends at or before it starts');
    }
  }

  if (endLocal.difference(startLocal).inDays > maxEventSpanDays) {
    return MappedEventIgnored('event spans more than $maxEventSpanDays days');
  }

  final title = (event.summary?.trim().isNotEmpty ?? false)
      ? event.summary!.trim()
      : '(no title)';

  final rows = <GoogleBlockRow>[];
  var dayStart = _startOfDay(startLocal);

  while (dayStart.isBefore(endLocal)) {
    final nextDay = _nextDay(dayStart);
    final segmentStart = startLocal.isAfter(dayStart) ? startLocal : dayStart;
    final segmentEnd = endLocal.isBefore(nextDay) ? endLocal : nextDay;

    // An event ending exactly at midnight contributes nothing to that day.
    if (segmentEnd.isAfter(segmentStart)) {
      rows.add(
        GoogleBlockRow(
          googleEventId: eventId,
          googleCalendarId: calendarId,
          title: title,
          startUtc: segmentStart.toUtc(),
          endUtc: segmentEnd.toUtc(),
          localDate: formatLocalDate(dayStart),
          isAllDay: isAllDay,
        ),
      );
    }
    dayStart = nextDay;
  }

  if (rows.isEmpty) return const MappedEventIgnored('event covers no days');
  return MappedEventUpsert(eventId, rows);
}

/// Whether this event is a mirror of something the app itself pushed.
///
/// Pulls run with `singleEvents: true`, so our own events come back — and a
/// habit's recurring master comes back expanded into instances, each carrying
/// `recurringEventId` pointing at the master we own. Importing either would
/// duplicate every block the user scheduled.
bool isLocallyOwned(gcal.Event event, Set<String> ownedEventIds) {
  final id = event.id;
  final parent = event.recurringEventId;
  return (id != null && ownedEventIds.contains(id)) ||
      (parent != null && ownedEventIds.contains(parent));
}

DateTime _midnight(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime _startOfDay(DateTime moment) =>
    DateTime(moment.year, moment.month, moment.day);

/// Next local midnight. Built from calendar fields, not `+ Duration(days: 1)`,
/// so a 23- or 25-hour DST day still advances exactly one day.
DateTime _nextDay(DateTime day) => DateTime(day.year, day.month, day.day + 1);
