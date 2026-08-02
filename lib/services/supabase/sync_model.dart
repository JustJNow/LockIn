import 'package:drift/drift.dart';

/// How a column is stored locally, which decides its conversion to Postgres.
///
/// Drift keeps `DateTime` as unix **seconds** and `bool` as 0/1, neither of
/// which Postgres accepts, so the mapping has to be explicit.
enum SyncColumnType { text, integer, boolean, timestamp }

class SyncColumn {
  const SyncColumn(this.name, this.type);

  final String name;
  final SyncColumnType type;
}

/// One syncable table, described once and driven generically.
///
/// Five hand-written push/pull pairs is how the tables quietly diverge — one
/// gains a column, another forgets a conversion.
class SyncTableSpec {
  const SyncTableSpec({
    required this.name,
    required this.columns,
  });

  /// Identical in Drift and Postgres.
  final String name;

  /// Every column that crosses the wire.
  ///
  /// Deliberately excludes `dirty` and `google_synced_at`: both describe *this
  /// device's* sync progress. Replicating them would tell another device that
  /// work it has never done is already finished.
  final List<SyncColumn> columns;

  List<String> get columnNames => [for (final c in columns) c.name];
}

/// FK order. Both directions must respect it — `PRAGMA foreign_keys = ON` is on
/// locally, so pulling a todo before its category fails outright.
///
/// Tombstones apply in reverse.
const syncTables = <SyncTableSpec>[
  SyncTableSpec(
    name: 'categories',
    columns: [
      SyncColumn('id', SyncColumnType.text),
      SyncColumn('name', SyncColumnType.text),
      SyncColumn('palette_key', SyncColumnType.text),
      SyncColumn('sort_order', SyncColumnType.integer),
      ..._meta,
    ],
  ),
  SyncTableSpec(
    name: 'todos',
    columns: [
      SyncColumn('id', SyncColumnType.text),
      SyncColumn('title', SyncColumnType.text),
      SyncColumn('notes', SyncColumnType.text),
      SyncColumn('duration_minutes', SyncColumnType.integer),
      SyncColumn('category_id', SyncColumnType.text),
      SyncColumn('completed_at', SyncColumnType.timestamp),
      ..._meta,
    ],
  ),
  SyncTableSpec(
    name: 'habits',
    columns: [
      SyncColumn('id', SyncColumnType.text),
      SyncColumn('title', SyncColumnType.text),
      SyncColumn('duration_minutes', SyncColumnType.integer),
      SyncColumn('rrule', SyncColumnType.text),
      SyncColumn('default_time_minutes', SyncColumnType.integer),
      SyncColumn('category_id', SyncColumnType.text),
      SyncColumn('active', SyncColumnType.boolean),
      SyncColumn('google_event_id', SyncColumnType.text),
      SyncColumn('google_calendar_id', SyncColumnType.text),
      ..._meta,
    ],
  ),
  SyncTableSpec(
    name: 'habit_occurrences',
    columns: [
      SyncColumn('id', SyncColumnType.text),
      SyncColumn('habit_id', SyncColumnType.text),
      // TEXT, not a date: the invariant is that this never converts timezone.
      SyncColumn('occurrence_date', SyncColumnType.text),
      SyncColumn('status', SyncColumnType.text),
      SyncColumn('completed_at', SyncColumnType.timestamp),
      ..._meta,
    ],
  ),
  SyncTableSpec(
    name: 'scheduled_blocks',
    columns: [
      SyncColumn('id', SyncColumnType.text),
      SyncColumn('source', SyncColumnType.text),
      SyncColumn('todo_id', SyncColumnType.text),
      SyncColumn('habit_occurrence_id', SyncColumnType.text),
      SyncColumn('title', SyncColumnType.text),
      SyncColumn('start_utc', SyncColumnType.timestamp),
      SyncColumn('end_utc', SyncColumnType.timestamp),
      SyncColumn('local_date', SyncColumnType.text),
      SyncColumn('google_event_id', SyncColumnType.text),
      SyncColumn('google_calendar_id', SyncColumnType.text),
      SyncColumn('is_all_day', SyncColumnType.boolean),
      ..._meta,
    ],
  ),
];

const _meta = <SyncColumn>[
  SyncColumn('created_at', SyncColumnType.timestamp),
  SyncColumn('updated_at', SyncColumnType.timestamp),
  SyncColumn('deleted_at', SyncColumnType.timestamp),
];

/// Whether a row arriving from the server should overwrite the local one.
///
/// Last-write-wins on `updated_at`. Equal timestamps keep the local row: the
/// two are almost certainly the same row echoing back, and rewriting it would
/// churn every Drift stream watching the table on every sync.
///
/// Known limit: `updated_at` is device clock time, so two devices with skewed
/// clocks can pick the wrong winner. Irrelevant at one device; a real fix needs
/// server-assigned versions.
bool shouldApplyRemote({
  required DateTime? localUpdatedAt,
  required DateTime remoteUpdatedAt,
}) {
  if (localUpdatedAt == null) return true;
  return remoteUpdatedAt.isAfter(localUpdatedAt);
}

// ---------------------------------------------------------------------------
// Value conversion
// ---------------------------------------------------------------------------

/// Local (Drift/SQLite) value to the JSON Postgres expects.
Object? localToRemoteValue(Object? value, SyncColumnType type) {
  if (value == null) return null;
  return switch (type) {
    SyncColumnType.text || SyncColumnType.integer => value,
    SyncColumnType.boolean => (value as int) != 0,
    SyncColumnType.timestamp =>
      DateTime.fromMillisecondsSinceEpoch((value as int) * 1000, isUtc: true)
          .toIso8601String(),
  };
}

/// Postgres JSON back to the representation Drift stores.
Object? remoteToLocalValue(Object? value, SyncColumnType type) {
  if (value == null) return null;
  return switch (type) {
    SyncColumnType.text => value as String,
    SyncColumnType.integer => (value as num).toInt(),
    SyncColumnType.boolean => (value == true || value == 1) ? 1 : 0,
    SyncColumnType.timestamp =>
      DateTime.parse(value as String).toUtc().millisecondsSinceEpoch ~/ 1000,
  };
}

/// Reads `updated_at` out of a remote row.
DateTime remoteUpdatedAt(Map<String, dynamic> remote) =>
    DateTime.parse(remote['updated_at'] as String).toUtc();

/// Drift variables for an upsert, in [spec] column order.
List<Variable> upsertVariables(
  SyncTableSpec spec,
  Map<String, dynamic> remote,
) {
  return [
    for (final column in spec.columns)
      Variable(remoteToLocalValue(remote[column.name], column.type)),
  ];
}

/// `INSERT ... ON CONFLICT(id) DO UPDATE`, with `dirty` forced to 0.
///
/// Pulled rows must land clean, or the pusher would immediately send them
/// straight back and the two devices would ping-pong forever.
String upsertSql(SyncTableSpec spec) {
  final names = spec.columnNames;
  final placeholders = List.filled(names.length, '?').join(', ');
  final assignments = [
    for (final name in names)
      if (name != 'id') '$name = excluded.$name',
    'dirty = 0',
  ].join(', ');

  return 'INSERT INTO ${spec.name} (${names.join(', ')}, dirty) '
      'VALUES ($placeholders, 0) '
      'ON CONFLICT(id) DO UPDATE SET $assignments';
}
