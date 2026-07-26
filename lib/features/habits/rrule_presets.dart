const _weekdayCodes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

/// Builds the RRULE string for the curated recurrence UI: either every day,
/// or a specific set of weekdays (0 = Monday .. 6 = Sunday). Raw RFC 5545
/// text entry is intentionally not exposed — see the habits note in
/// CLAUDE.md.
String buildRrulePreset({required bool daily, required Set<int> weekdays}) {
  if (daily) return 'FREQ=DAILY';
  final sorted = weekdays.toList()..sort();
  final codes = sorted.map((i) => _weekdayCodes[i]).join(',');
  return 'FREQ=WEEKLY;BYDAY=$codes';
}

typedef RrulePreset = ({bool daily, Set<int> weekdays});

/// Reverses [buildRrulePreset] for the edit form.
RrulePreset parseRrulePreset(String rrule) {
  if (rrule.contains('FREQ=DAILY')) {
    return (daily: true, weekdays: <int>{});
  }
  final match = RegExp('BYDAY=([A-Z,]+)').firstMatch(rrule);
  final codes = match?.group(1)?.split(',') ?? const [];
  final weekdays = {
    for (final code in codes)
      if (_weekdayCodes.contains(code)) _weekdayCodes.indexOf(code),
  };
  return (daily: false, weekdays: weekdays);
}
