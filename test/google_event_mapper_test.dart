import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/calendar/v3.dart' as gcal;

import 'package:buzzee/services/google/google_event_mapper.dart';

gcal.Event _timed({
  String? id = 'evt',
  String? summary = 'Standup',
  DateTime? start,
  DateTime? end,
  String? status,
  String? recurringEventId,
}) {
  return gcal.Event()
    ..id = id
    ..summary = summary
    ..status = status
    ..recurringEventId = recurringEventId
    ..start = start == null ? null : (gcal.EventDateTime()..dateTime = start)
    ..end = end == null ? null : (gcal.EventDateTime()..dateTime = end);
}

gcal.Event _allDay({
  String id = 'evt',
  String summary = 'Conference',
  required DateTime startDate,
  DateTime? endDate,
}) {
  return gcal.Event()
    ..id = id
    ..summary = summary
    ..start = (gcal.EventDateTime()..date = startDate)
    ..end = endDate == null ? null : (gcal.EventDateTime()..date = endDate);
}

void main() {
  group('timed events', () {
    test('a same-day event maps to exactly one row', () {
      final result = mapGoogleEvent(
        _timed(
          start: DateTime(2026, 8, 3, 9),
          end: DateTime(2026, 8, 3, 9, 30),
        ),
        'primary',
      );

      final upsert = result as MappedEventUpsert;
      expect(upsert.eventId, 'evt');
      expect(upsert.rows, hasLength(1));

      final row = upsert.rows.single;
      expect(row.title, 'Standup');
      expect(row.localDate, '2026-08-03');
      expect(row.isAllDay, isFalse);
      expect(row.googleCalendarId, 'primary');
      expect(row.startUtc.toLocal(), DateTime(2026, 8, 3, 9));
      expect(row.endUtc.toLocal(), DateTime(2026, 8, 3, 9, 30));
    });

    test('an event crossing midnight lands on both days, clamped', () {
      // Without the split, Tuesday morning looks free even though it isn't.
      final result = mapGoogleEvent(
        _timed(
          summary: 'Night shift',
          start: DateTime(2026, 8, 3, 22),
          end: DateTime(2026, 8, 4, 2),
        ),
        'primary',
      );

      final rows = (result as MappedEventUpsert).rows;
      expect(rows.map((r) => r.localDate), ['2026-08-03', '2026-08-04']);
      expect(rows[0].startUtc.toLocal(), DateTime(2026, 8, 3, 22));
      expect(rows[0].endUtc.toLocal(), DateTime(2026, 8, 4));
      expect(rows[1].startUtc.toLocal(), DateTime(2026, 8, 4));
      expect(rows[1].endUtc.toLocal(), DateTime(2026, 8, 4, 2));
      // Both rows share one event id — hence the (id, localDate) upsert key.
      expect(rows.map((r) => r.googleEventId).toSet(), {'evt'});
    });

    test('an event ending exactly at midnight does not touch the next day', () {
      final result = mapGoogleEvent(
        _timed(
          start: DateTime(2026, 8, 3, 23),
          end: DateTime(2026, 8, 4),
        ),
        'primary',
      );

      final rows = (result as MappedEventUpsert).rows;
      expect(rows, hasLength(1));
      expect(rows.single.localDate, '2026-08-03');
    });

    test('an untitled event still renders', () {
      final result = mapGoogleEvent(
        _timed(
          summary: '  ',
          start: DateTime(2026, 8, 3, 9),
          end: DateTime(2026, 8, 3, 10),
        ),
        'primary',
      );
      expect((result as MappedEventUpsert).rows.single.title, '(no title)');
    });
  });

  group('all-day events', () {
    test('a one-day event spans that day only', () {
      // Google's end date is exclusive: a single day ends the next morning.
      final result = mapGoogleEvent(
        _allDay(
          startDate: DateTime(2026, 8, 3),
          endDate: DateTime(2026, 8, 4),
        ),
        'primary',
      );

      final rows = (result as MappedEventUpsert).rows;
      expect(rows, hasLength(1));
      expect(rows.single.localDate, '2026-08-03');
      expect(rows.single.isAllDay, isTrue);
      expect(rows.single.startUtc.toLocal(), DateTime(2026, 8, 3));
      expect(rows.single.endUtc.toLocal(), DateTime(2026, 8, 4));
    });

    test('a multi-day event expands to one row per day', () {
      final result = mapGoogleEvent(
        _allDay(
          summary: 'Berlin trip',
          startDate: DateTime(2026, 8, 3),
          endDate: DateTime(2026, 8, 6),
        ),
        'primary',
      );

      final rows = (result as MappedEventUpsert).rows;
      expect(
        rows.map((r) => r.localDate),
        ['2026-08-03', '2026-08-04', '2026-08-05'],
      );
      expect(rows.every((r) => r.isAllDay), isTrue);
      expect(rows.every((r) => r.googleEventId == 'evt'), isTrue);
      expect(rows.every((r) => r.endUtc.isAfter(r.startUtc)), isTrue,
          reason: 'end_utc > start_utc is a CHECK constraint');
    });

    test('a missing end date is treated as a single day', () {
      final result = mapGoogleEvent(
        _allDay(startDate: DateTime(2026, 8, 3)),
        'primary',
      );
      expect((result as MappedEventUpsert).rows, hasLength(1));
    });

    test('a non-advancing end date is treated as a single day', () {
      final result = mapGoogleEvent(
        _allDay(
          startDate: DateTime(2026, 8, 3),
          endDate: DateTime(2026, 8, 3),
        ),
        'primary',
      );
      expect((result as MappedEventUpsert).rows, hasLength(1));
    });
  });

  group('events that must not become blocks', () {
    test('a cancelled event maps to a deletion', () {
      final result = mapGoogleEvent(
        _timed(
          status: 'cancelled',
          start: DateTime(2026, 8, 3, 9),
          end: DateTime(2026, 8, 3, 10),
        ),
        'primary',
      );
      expect(result, isA<MappedEventDeleted>());
      expect((result as MappedEventDeleted).eventId, 'evt');
    });

    test('a cancelled event with no times still maps to a deletion', () {
      // Incremental syncs return cancelled events as a bare id plus status.
      final result = mapGoogleEvent(
        _timed(status: 'cancelled', start: null, end: null),
        'primary',
      );
      expect(result, isA<MappedEventDeleted>());
    });

    test('a timed event with no end is ignored rather than guessed at', () {
      final result = mapGoogleEvent(
        _timed(start: DateTime(2026, 8, 3, 9), end: null),
        'primary',
      );
      expect(result, isA<MappedEventIgnored>());
    });

    test('a zero-length event is ignored', () {
      final at = DateTime(2026, 8, 3, 9);
      expect(
        mapGoogleEvent(_timed(start: at, end: at), 'primary'),
        isA<MappedEventIgnored>(),
      );
    });

    test('an event with no id is ignored', () {
      final result = mapGoogleEvent(
        _timed(
          id: null,
          start: DateTime(2026, 8, 3, 9),
          end: DateTime(2026, 8, 3, 10),
        ),
        'primary',
      );
      expect(result, isA<MappedEventIgnored>());
    });

    test('an absurdly long event is ignored rather than expanded', () {
      final result = mapGoogleEvent(
        _allDay(
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2030, 1, 1),
        ),
        'primary',
      );
      expect(result, isA<MappedEventIgnored>());
    });
  });

  group('echo suppression', () {
    test('skips an event this app created', () {
      expect(isLocallyOwned(_timed(id: 'ours'), {'ours'}), isTrue);
    });

    test('skips an instance of a recurring event this app created', () {
      // The habit master expands into instances with their own ids; only
      // recurringEventId ties them back to what we own. Missing this check is
      // how every habit ends up doubled on the grid.
      final instance = _timed(
        id: 'ours_20260803T070000Z',
        recurringEventId: 'ours',
      );
      expect(isLocallyOwned(instance, {'ours'}), isTrue);
    });

    test('keeps a genuinely external event', () {
      expect(isLocallyOwned(_timed(id: 'theirs'), {'ours'}), isFalse);
    });

    test('keeps an external recurring instance', () {
      final instance = _timed(id: 'theirs_1', recurringEventId: 'theirs');
      expect(isLocallyOwned(instance, {'ours'}), isFalse);
    });
  });
}
