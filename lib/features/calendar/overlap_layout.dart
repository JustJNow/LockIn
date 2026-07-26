/// One block's interval to lay out, identified by [id] so results map back
/// to widgets.
class LayoutInterval {
  const LayoutInterval({
    required this.id,
    required this.start,
    required this.end,
  });

  final String id;
  final DateTime start;
  final DateTime end;
}

/// [left]/[width] are fractions (0.0-1.0) of the available column width.
class LayoutResult {
  const LayoutResult({
    required this.id,
    required this.left,
    required this.width,
  });

  final String id;
  final double left;
  final double width;
}

/// Clusters transitively-overlapping intervals and splits each cluster's
/// width evenly across its max concurrent overlap, so intersecting blocks
/// render as side-by-side columns instead of stacking on top of each other.
///
/// Pure and widget-free by design — see the calendar-grid note in
/// CLAUDE.md: this is the piece that must stay unit-testable without a
/// widget tree.
List<LayoutResult> layoutOverlaps(List<LayoutInterval> intervals) {
  if (intervals.isEmpty) return const [];

  final sorted = [...intervals]..sort((a, b) => a.start.compareTo(b.start));
  final results = <LayoutResult>[];

  var clusterStart = 0;
  var clusterEnd = sorted.first.end;

  for (var i = 1; i < sorted.length; i++) {
    final interval = sorted[i];
    if (interval.start.isBefore(clusterEnd)) {
      if (interval.end.isAfter(clusterEnd)) clusterEnd = interval.end;
    } else {
      results.addAll(_layoutCluster(sorted.sublist(clusterStart, i)));
      clusterStart = i;
      clusterEnd = interval.end;
    }
  }
  results.addAll(_layoutCluster(sorted.sublist(clusterStart)));

  return results;
}

List<LayoutResult> _layoutCluster(List<LayoutInterval> cluster) {
  // Greedy column assignment: each interval goes into the first column whose
  // last-placed interval has already ended by the time this one starts.
  final columnEnds = <DateTime>[];
  final columnOf = <int>[];

  for (final interval in cluster) {
    var placed = false;
    for (var col = 0; col < columnEnds.length; col++) {
      if (!interval.start.isBefore(columnEnds[col])) {
        columnEnds[col] = interval.end;
        columnOf.add(col);
        placed = true;
        break;
      }
    }
    if (!placed) {
      columnEnds.add(interval.end);
      columnOf.add(columnEnds.length - 1);
    }
  }

  final width = 1 / columnEnds.length;
  return [
    for (var i = 0; i < cluster.length; i++)
      LayoutResult(
        id: cluster[i].id,
        left: columnOf[i] * width,
        width: width,
      ),
  ];
}
