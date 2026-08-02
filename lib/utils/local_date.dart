/// Formats [date] as ISO `YYYY-MM-DD` using [date]'s own calendar fields —
/// no timezone conversion. This is the canonical form for `local_date` /
/// `occurrence_date` columns (see the note in database.dart).
String formatLocalDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Today's date in the device's local timezone, formatted per
/// [formatLocalDate].
String todayLocalDate() => formatLocalDate(DateTime.now());

/// Whether [a] and [b] fall on the same calendar day, ignoring time-of-day.
bool isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Resolves an ISO `YYYY-MM-DD` [localDate] plus [minutesPastMidnight] into a
/// local [DateTime].
///
/// Built from calendar fields rather than `midnight.add(Duration(...))` on
/// purpose: `Duration` is absolute elapsed time, so adding 8h to midnight on a
/// DST transition day lands on 07:00 or 09:00. The whole point of storing
/// dates as text is that a habit at 08:00 stays at 08:00.
DateTime localDateAt(String localDate, int minutesPastMidnight) {
  return DateTime(
    int.parse(localDate.substring(0, 4)),
    int.parse(localDate.substring(5, 7)),
    int.parse(localDate.substring(8, 10)),
    minutesPastMidnight ~/ 60,
    minutesPastMidnight % 60,
  );
}
