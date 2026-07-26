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
