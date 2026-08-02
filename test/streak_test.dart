import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';

void main() {
  group('computeStreak', () {
    test('skipped entries are excused and do not break the streak', () {
      final entries = [
        const StreakEntry(date: '2026-07-24', status: OccurrenceStatus.done),
        const StreakEntry(
            date: '2026-07-23', status: OccurrenceStatus.skipped),
        const StreakEntry(date: '2026-07-22', status: OccurrenceStatus.done),
        const StreakEntry(date: '2026-07-21', status: OccurrenceStatus.done),
      ];
      expect(computeStreak(entries, '2026-07-24'), 3);
    });

    test('a past pending occurrence ends the streak', () {
      final entries = [
        const StreakEntry(date: '2026-07-24', status: OccurrenceStatus.done),
        const StreakEntry(
            date: '2026-07-23', status: OccurrenceStatus.pending),
        const StreakEntry(date: '2026-07-22', status: OccurrenceStatus.done),
      ];
      expect(computeStreak(entries, '2026-07-24'), 1);
    });

    test("today's pending passes through without breaking or counting", () {
      final entries = [
        const StreakEntry(
            date: '2026-07-24', status: OccurrenceStatus.pending),
        const StreakEntry(date: '2026-07-22', status: OccurrenceStatus.done),
        const StreakEntry(date: '2026-07-20', status: OccurrenceStatus.done),
      ];
      expect(computeStreak(entries, '2026-07-24'), 2);
    });

    test('a Mon/Wed/Fri habit does not break on the missing Tuesday', () {
      // 2026-07-20 is a Monday, 07-22 a Wednesday, 07-24 a Friday — no
      // Tuesday/Thursday rows exist because they were never materialised
      // for this habit's RRULE.
      final entries = [
        const StreakEntry(date: '2026-07-24', status: OccurrenceStatus.done),
        const StreakEntry(date: '2026-07-22', status: OccurrenceStatus.done),
        const StreakEntry(date: '2026-07-20', status: OccurrenceStatus.done),
      ];
      expect(computeStreak(entries, '2026-07-24'), 3);
    });

    test('an empty history has no streak', () {
      expect(computeStreak(const [], '2026-07-24'), 0);
    });
  });
}
