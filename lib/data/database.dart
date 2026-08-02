import 'package:drift/drift.dart';

part 'database.g.dart';

// ---------------------------------------------------------------------------
// Enums
// ---------------------------------------------------------------------------

/// Where a scheduled block came from. `google` blocks are read-only mirrors of
/// external calendar events and are never draggable in the UI.
enum BlockSource { local, google }

/// `skipped` means "excused" — it does not break a streak. `pending` on a past
/// date does break it.
enum OccurrenceStatus { pending, done, skipped }

enum QuotaWindow { hourly, daily }

// ---------------------------------------------------------------------------
// Streak walk
// ---------------------------------------------------------------------------

/// One occurrence's date and status — the minimum needed to walk a streak.
/// Kept separate from the generated [HabitOccurrence] row so the walk can be
/// unit tested with hand-built sequences instead of full Drift rows.
class StreakEntry {
  const StreakEntry({required this.date, required this.status});

  final String date;
  final OccurrenceStatus status;
}

/// Walks [occurrencesDescByDate] (must be sorted newest-first) and returns
/// the current streak as of [todayLocalDate] — see [AppDatabase.currentStreak]
/// for the invariant this encodes.
int computeStreak(
  List<StreakEntry> occurrencesDescByDate,
  String todayLocalDate,
) {
  var streak = 0;
  for (final entry in occurrencesDescByDate) {
    switch (entry.status) {
      case OccurrenceStatus.done:
        streak++;
      case OccurrenceStatus.skipped:
        continue;
      case OccurrenceStatus.pending:
        if (entry.date == todayLocalDate) continue;
        return streak;
    }
  }
  return streak;
}

// ---------------------------------------------------------------------------
// Shared column sets
// ---------------------------------------------------------------------------

/// Applied to every table that syncs to Supabase.
///
/// `deletedAt` is a tombstone — never hard-delete a syncable row, or the
/// deletion will not propagate to other devices. `dirty` marks rows with local
/// changes that have not yet been pushed.
mixin SyncMeta on Table {
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  BoolColumn get dirty => boolean().withDefault(const Constant(true))();
}

// ---------------------------------------------------------------------------
// Syncable tables
// ---------------------------------------------------------------------------

/// User-defined groupings: Food, Fitness, Tech, House, ...
///
/// `paletteKey` stores a key into a curated palette map in Dart (e.g. 'coral'),
/// not a hex value. One key resolves to a light-mode pair and a dark-mode pair
/// of tones — fill and accent — so blocks stay legible in both themes and the
/// palette can be retuned later without a data migration.
class Categories extends Table with SyncMeta {
  TextColumn get id => text()();
  TextColumn get name => text().withLength(min: 1, max: 60)();
  TextColumn get paletteKey => text()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// One-shot tasks. Duration is known at creation time even while unscheduled —
/// that is what lets a drop onto the grid need only a start time.
///
/// "Unscheduled" is not a flag: it is the absence of a row in [ScheduledBlocks].
@TableIndex(name: 'idx_todos_category', columns: {#categoryId})
class Todos extends Table with SyncMeta {
  TextColumn get id => text()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  TextColumn get notes => text().nullable()();
  IntColumn get durationMinutes => integer()();

  /// Null means unassigned. Nulled out (not cascaded) when a category is
  /// soft-deleted — see [AppDatabase.softDeleteCategory].
  TextColumn get categoryId =>
      text().nullable().references(Categories, #id)();

  DateTimeColumn get completedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A recurring template. Habits themselves are never scheduled — they generate
/// [HabitOccurrences], and those are what land on the calendar.
@TableIndex(name: 'idx_habits_category', columns: {#categoryId})
class Habits extends Table with SyncMeta {
  TextColumn get id => text()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  IntColumn get durationMinutes => integer()();

  /// RFC 5545 recurrence rule, e.g. 'FREQ=WEEKLY;BYDAY=MO,WE,FR'.
  TextColumn get rrule => text()();

  /// Minutes past local midnight, used to pre-place generated occurrences.
  /// Null means the occurrence is generated unscheduled and lands in the tray.
  IntColumn get defaultTimeMinutes => integer().nullable()();

  TextColumn get categoryId =>
      text().nullable().references(Categories, #id)();

  BoolColumn get active => boolean().withDefault(const Constant(true))();

  /// The single *recurring* Google event mirroring this habit, RRULE and all —
  /// not one event per occurrence. Only habits with a `defaultTimeMinutes` get
  /// one, since a recurring event needs a time. Individual occurrences the user
  /// has moved become instance exceptions on this master.
  TextColumn get googleEventId => text().nullable()();
  TextColumn get googleCalendarId => text().nullable()();

  /// Watermark for the Google pusher — see the note on
  /// [ScheduledBlocks.googleSyncedAt].
  DateTimeColumn get googleSyncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A single instance of a habit on a single local date.
///
/// Materialised for a rolling window (~60 days ahead) rather than computed from
/// the rrule at query time. This makes rescheduling one instance a plain row
/// update instead of a recurrence-exception mechanism, and makes the streak walk
/// a simple ordered scan.
@TableIndex(name: 'idx_occ_habit_date', columns: {#habitId, #occurrenceDate})
class HabitOccurrences extends Table with SyncMeta {
  TextColumn get id => text()();
  TextColumn get habitId => text().references(Habits, #id)();

  /// ISO 'YYYY-MM-DD' in the user's local zone. Stored as text, not DateTime,
  /// so it cannot drift across timezone changes or DST.
  TextColumn get occurrenceDate => text().withLength(min: 10, max: 10)();

  TextColumn get status =>
      textEnum<OccurrenceStatus>().withDefault(const Constant('pending'))();
  DateTimeColumn get completedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {habitId, occurrenceDate},
      ];
}

/// Everything that occupies space on the calendar grid: scheduled todos,
/// scheduled habit occurrences, and read-only mirrors of Google events.
///
/// Keeping scheduling in one table means the day view is one query, drag-and-drop
/// writes to one table, and calendar sync operates on one table.
@TableIndex(name: 'idx_blocks_local_date', columns: {#localDate})
@TableIndex(name: 'idx_blocks_google_event', columns: {#googleEventId})
class ScheduledBlocks extends Table with SyncMeta {
  TextColumn get id => text()();
  TextColumn get source => textEnum<BlockSource>()();

  /// Exactly one of these is set for local blocks; both are null for Google ones.
  TextColumn get todoId => text().nullable().references(Todos, #id)();
  TextColumn get habitOccurrenceId =>
      text().nullable().references(HabitOccurrences, #id)();

  /// Denormalised so Google-sourced blocks (which have no owning row) can render
  /// without a join.
  TextColumn get title => text()();

  DateTimeColumn get startUtc => dateTime()();
  DateTimeColumn get endUtc => dateTime()();

  /// ISO 'YYYY-MM-DD'. Denormalised on purpose: the day view queries against it,
  /// and deriving it from startUtc at query time would defeat the index.
  TextColumn get localDate => text().withLength(min: 10, max: 10)();

  TextColumn get googleEventId => text().nullable()();
  TextColumn get googleCalendarId => text().nullable()();

  /// Watermark for the Google pusher, deliberately separate from [dirty].
  ///
  /// `dirty` belongs to the Supabase layer. If Google cleared it, a change
  /// pushed to Google would never reach Supabase. A row needs pushing when
  /// `google_synced_at IS NULL OR updated_at > google_synced_at`, which covers
  /// creates, edits and tombstones with one predicate.
  DateTimeColumn get googleSyncedAt => dateTime().nullable()();

  /// All-day Google events (birthdays, OOO, multi-day trips) render in a strip
  /// above the grid, not as a block spanning the whole column. A multi-day
  /// event is stored as one row per day, all sharing one `googleEventId`.
  BoolColumn get isAllDay => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => [
        'CHECK (todo_id IS NULL OR habit_occurrence_id IS NULL)',
        "CHECK (source <> 'google' OR "
            '(todo_id IS NULL AND habit_occurrence_id IS NULL))',
        "CHECK (source <> 'local' OR "
            '(todo_id IS NOT NULL OR habit_occurrence_id IS NOT NULL))',
        'CHECK (end_utc > start_utc)',
      ];
}

// ---------------------------------------------------------------------------
// Local-only tables — never synced to Supabase
// ---------------------------------------------------------------------------

/// Device-local key/value scratch space for sync bookkeeping: the Google
/// `nextSyncToken`, which calendar is mirrored, when the last pull ran, which
/// account is connected.
///
/// Local-only and no SyncMeta by design — a sync token is meaningless on
/// another device, and syncing the bookkeeping of a sync is a good way to lose
/// data twice.
class LocalSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Quota rules enforced by the native Kotlin blocker module.
/// Device-specific, so these deliberately carry no SyncMeta.
class BlockingRules extends Table {
  TextColumn get id => text()();
  TextColumn get packageName => text()();
  IntColumn get quotaMinutes => integer()();
  TextColumn get window => textEnum<QuotaWindow>()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {packageName, window},
      ];
}

/// Foreground-time samples written by the native module, bucketed by window.
/// High volume and meaningless on another device — prune anything older than a
/// few days rather than syncing it.
@TableIndex(name: 'idx_usage_pkg_window', columns: {#packageName, #windowStartUtc})
class AppUsageSamples extends Table {
  TextColumn get id => text()();
  TextColumn get packageName => text()();
  DateTimeColumn get windowStartUtc => dateTime()();
  IntColumn get foregroundSeconds => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

// ---------------------------------------------------------------------------
// Read model for the calendar grid
// ---------------------------------------------------------------------------

/// Flat row the calendar widget consumes. It never sees the joins.
///
/// [paletteKey] is null for both Google blocks and unassigned local blocks —
/// disambiguate on [source] when picking the visual treatment.
class CalendarBlock {
  final String id;
  final BlockSource source;
  final String title;
  final DateTime startUtc;
  final DateTime endUtc;
  final String? todoId;
  final String? habitOccurrenceId;
  final String? habitId;
  final String? paletteKey;
  final String? categoryName;
  final bool isDone;
  final bool isAllDay;

  const CalendarBlock({
    required this.id,
    required this.source,
    required this.title,
    required this.startUtc,
    required this.endUtc,
    required this.todoId,
    required this.habitOccurrenceId,
    required this.habitId,
    required this.paletteKey,
    required this.categoryName,
    required this.isDone,
    required this.isAllDay,
  });

  bool get isDraggable => source == BlockSource.local;
}

const _calendarBlockSql = '''
SELECT
  b.id                AS id,
  b.source            AS source,
  b.title             AS title,
  b.start_utc         AS start_utc,
  b.end_utc           AS end_utc,
  b.todo_id           AS todo_id,
  b.habit_occurrence_id AS habit_occurrence_id,
  h.id                AS habit_id,
  COALESCE(tc.palette_key, hc.palette_key) AS palette_key,
  COALESCE(tc.name, hc.name)               AS category_name,
  CASE
    WHEN b.todo_id IS NOT NULL THEN (t.completed_at IS NOT NULL)
    WHEN b.habit_occurrence_id IS NOT NULL THEN (ho.status = 'done')
    ELSE 0
  END AS is_done,
  b.is_all_day        AS is_all_day
FROM scheduled_blocks b
LEFT JOIN todos t
       ON t.id = b.todo_id AND t.deleted_at IS NULL
LEFT JOIN categories tc
       ON tc.id = t.category_id AND tc.deleted_at IS NULL
LEFT JOIN habit_occurrences ho
       ON ho.id = b.habit_occurrence_id AND ho.deleted_at IS NULL
LEFT JOIN habits h
       ON h.id = ho.habit_id AND h.deleted_at IS NULL
LEFT JOIN categories hc
       ON hc.id = h.category_id AND hc.deleted_at IS NULL
WHERE b.deleted_at IS NULL
  AND b.local_date = ?1
  AND b.is_all_day = ?2
ORDER BY b.start_utc
''';

// ---------------------------------------------------------------------------
// Database
// ---------------------------------------------------------------------------

@DriftDatabase(
  tables: [
    Categories,
    Todos,
    Habits,
    HabitOccurrences,
    ScheduledBlocks,
    LocalSettings,
    BlockingRules,
    AppUsageSamples,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          // v2: Google Calendar sync — mirror ids, push watermarks, an all-day
          // flag, and somewhere to keep the sync token.
          if (from < 2) {
            await m.addColumn(habits, habits.googleEventId);
            await m.addColumn(habits, habits.googleCalendarId);
            await m.addColumn(habits, habits.googleSyncedAt);
            await m.addColumn(scheduledBlocks, scheduledBlocks.googleSyncedAt);
            await m.addColumn(scheduledBlocks, scheduledBlocks.isAllDay);
            await m.createTable(localSettings);
          }
        },
        beforeOpen: (details) async {
          // SQLite ignores foreign keys unless this is enabled per connection.
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  // -- Local settings --------------------------------------------------------

  Future<String?> readSetting(String key) async {
    final row = await (select(localSettings)..where((s) => s.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> writeSetting(String key, String value) {
    return into(localSettings).insertOnConflictUpdate(
      LocalSettingsCompanion.insert(key: key, value: value),
    );
  }

  Future<void> deleteSetting(String key) =>
      (delete(localSettings)..where((s) => s.key.equals(key))).go();

  // -- Calendar ------------------------------------------------------------

  /// Live day view of *timed* blocks. Re-emits on any write that touches the
  /// joined tables, so a drag-and-drop updates the grid with no manual refresh.
  ///
  /// All-day Google events are excluded — they'd otherwise render as a block
  /// covering the entire column. See [watchAllDayEvents].
  Stream<List<CalendarBlock>> watchDay(String localDate) =>
      _watchBlocks(localDate, allDay: false);

  /// All-day events on [localDate], for the strip above the grid. A multi-day
  /// event contributes one row per day it spans.
  Stream<List<CalendarBlock>> watchAllDayEvents(String localDate) =>
      _watchBlocks(localDate, allDay: true);

  Stream<List<CalendarBlock>> _watchBlocks(
    String localDate, {
    required bool allDay,
  }) {
    return customSelect(
      _calendarBlockSql,
      variables: [
        Variable.withString(localDate),
        Variable.withBool(allDay),
      ],
      readsFrom: {
        scheduledBlocks,
        todos,
        habits,
        habitOccurrences,
        categories,
      },
    ).watch().map(
          (rows) => rows
              .map(
                (r) => CalendarBlock(
                  id: r.read<String>('id'),
                  source: BlockSource.values.byName(r.read<String>('source')),
                  title: r.read<String>('title'),
                  startUtc: r.read<DateTime>('start_utc'),
                  endUtc: r.read<DateTime>('end_utc'),
                  todoId: r.readNullable<String>('todo_id'),
                  habitOccurrenceId:
                      r.readNullable<String>('habit_occurrence_id'),
                  habitId: r.readNullable<String>('habit_id'),
                  paletteKey: r.readNullable<String>('palette_key'),
                  categoryName: r.readNullable<String>('category_name'),
                  isDone: r.read<int>('is_done') != 0,
                  isAllDay: r.read<int>('is_all_day') != 0,
                ),
              )
              .toList(),
        );
  }

  // -- Tray ----------------------------------------------------------------

  /// Unscheduled, incomplete todos: no block points at them.
  Stream<List<Todo>> watchUnscheduledTodos() {
    final blocked = selectOnly(scheduledBlocks)
      ..addColumns([scheduledBlocks.todoId])
      ..where(scheduledBlocks.todoId.isNotNull() &
          scheduledBlocks.deletedAt.isNull());

    return (select(todos)
          ..where((t) =>
              t.deletedAt.isNull() &
              t.completedAt.isNull() &
              t.id.isNotInQuery(blocked))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  // -- Categories ----------------------------------------------------------

  /// Soft-deletes a category and detaches its contents in one transaction.
  ///
  /// Cascading the delete would silently destroy the user's todos; leaving the
  /// FK dangling would point them at a row the UI no longer shows. Nulling the
  /// FK makes them reappear as unassigned, which is what people expect.
  Future<void> softDeleteCategory(String categoryId) {
    final now = DateTime.now().toUtc();
    return transaction(() async {
      await (update(todos)..where((t) => t.categoryId.equals(categoryId)))
          .write(TodosCompanion(
        categoryId: const Value(null),
        updatedAt: Value(now),
        dirty: const Value(true),
      ));

      await (update(habits)..where((h) => h.categoryId.equals(categoryId)))
          .write(HabitsCompanion(
        categoryId: const Value(null),
        updatedAt: Value(now),
        dirty: const Value(true),
      ));

      await (update(categories)..where((c) => c.id.equals(categoryId)))
          .write(CategoriesCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(true),
      ));
    });
  }

  // -- Streaks -------------------------------------------------------------

  /// Current streak, derived — never stored.
  ///
  /// Because occurrences are materialised from the rrule, consecutive rows
  /// already *are* the habit's schedule. A Mon/Wed/Fri habit therefore does not
  /// break on Tuesday: no Tuesday row exists to break it.
  ///
  /// `skipped` is excused and passes through. Today still `pending` passes
  /// through too — the day isn't over yet.
  Future<int> currentStreak(String habitId, String todayLocalDate) async {
    final rows = await (select(habitOccurrences)
          ..where((o) =>
              o.habitId.equals(habitId) &
              o.deletedAt.isNull() &
              o.occurrenceDate.isSmallerOrEqualValue(todayLocalDate))
          ..orderBy([(o) => OrderingTerm.desc(o.occurrenceDate)]))
        .get();

    return computeStreak(
      [for (final o in rows) StreakEntry(date: o.occurrenceDate, status: o.status)],
      todayLocalDate,
    );
  }

  // -- Reporting -----------------------------------------------------------

  /// Minutes per category over a local-date range. Falls out of the model for
  /// free — every block has a duration and, transitively, a category.
  Future<Map<String?, int>> minutesByCategory(String fromDate, String toDate) async {
    final rows = await customSelect(
      '''
      SELECT COALESCE(tc.name, hc.name) AS category_name,
             SUM((julianday(b.end_utc) - julianday(b.start_utc)) * 1440) AS minutes
      FROM scheduled_blocks b
      LEFT JOIN todos t              ON t.id = b.todo_id AND t.deleted_at IS NULL
      LEFT JOIN categories tc        ON tc.id = t.category_id
      LEFT JOIN habit_occurrences ho ON ho.id = b.habit_occurrence_id
      LEFT JOIN habits h             ON h.id = ho.habit_id AND h.deleted_at IS NULL
      LEFT JOIN categories hc        ON hc.id = h.category_id
      WHERE b.deleted_at IS NULL
        AND b.source = 'local'
        AND b.local_date BETWEEN ?1 AND ?2
      GROUP BY category_name
      ''',
      variables: [
        Variable.withString(fromDate),
        Variable.withString(toDate),
      ],
      readsFrom: {scheduledBlocks, todos, habits, habitOccurrences, categories},
    ).get();

    return {
      for (final r in rows)
        r.readNullable<String>('category_name'):
            (r.read<double>('minutes')).round(),
    };
  }
}
