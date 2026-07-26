import 'package:flutter_test/flutter_test.dart';

import 'package:lockin/features/calendar/overlap_layout.dart';

LayoutInterval _iv(String id, int startMin, int endMin) {
  final base = DateTime(2026, 7, 26);
  return LayoutInterval(
    id: id,
    start: base.add(Duration(minutes: startMin)),
    end: base.add(Duration(minutes: endMin)),
  );
}

void main() {
  group('layoutOverlaps', () {
    test('no overlap: each block gets the full width', () {
      final result = layoutOverlaps([
        _iv('a', 0, 30),
        _iv('b', 60, 90),
        _iv('c', 120, 150),
      ]);

      for (final r in result) {
        expect(r.left, 0);
        expect(r.width, 1);
      }
    });

    test('adjacent but not overlapping: touching endpoints do not cluster',
        () {
      final result = layoutOverlaps([_iv('a', 0, 30), _iv('b', 30, 60)]);

      for (final r in result) {
        expect(r.left, 0);
        expect(r.width, 1);
      }
    });

    test('full overlap: three identical intervals split into three columns',
        () {
      final result = layoutOverlaps([
        _iv('a', 0, 60),
        _iv('b', 0, 60),
        _iv('c', 0, 60),
      ]);
      final byId = {for (final r in result) r.id: r};

      for (final r in result) {
        expect(r.width, closeTo(1 / 3, 1e-9));
      }
      // Each interval landed in its own column: three distinct left offsets.
      final lefts = {byId['a']!.left, byId['b']!.left, byId['c']!.left};
      expect(lefts, hasLength(3));
    });

    test('staggered overlap: a chain of three shares two columns', () {
      // a=[0,60], b=[30,90], c=[80,120]. a-b overlap, b-c overlap, a-c do
      // not — but all three still form one transitively-merged cluster.
      final result = layoutOverlaps([
        _iv('a', 0, 60),
        _iv('b', 30, 90),
        _iv('c', 80, 120),
      ]);
      final byId = {for (final r in result) r.id: r};

      for (final r in result) {
        expect(r.width, closeTo(0.5, 1e-9));
      }
      // b conflicts with both a and c, so it gets its own column; a and c
      // don't conflict with each other and can share the other column.
      expect(byId['a']!.left, byId['c']!.left);
      expect(byId['b']!.left, isNot(byId['a']!.left));
    });
  });
}

