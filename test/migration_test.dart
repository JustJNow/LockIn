import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:buzzee/data/database.dart';

/// The v1 schema verbatim, as shipped before Google Calendar support: the v2
/// columns (`habits.google_*`, `scheduled_blocks.google_synced_at`,
/// `scheduled_blocks.is_all_day`) and the `local_settings` table are absent.
///
/// Hard-coded rather than generated because the point is to pin down what is
/// actually on the user's device — regenerating it from the current schema
/// would make the test agree with whatever the code does today.
const _v1Schema = [
  '''
CREATE TABLE "categories" (
  "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "deleted_at" INTEGER NULL,
  "dirty" INTEGER NOT NULL DEFAULT 1 CHECK ("dirty" IN (0, 1)),
  "id" TEXT NOT NULL, "name" TEXT NOT NULL, "palette_key" TEXT NOT NULL,
  "sort_order" INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY ("id"))''',
  '''
CREATE TABLE "todos" (
  "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "deleted_at" INTEGER NULL,
  "dirty" INTEGER NOT NULL DEFAULT 1 CHECK ("dirty" IN (0, 1)),
  "id" TEXT NOT NULL, "title" TEXT NOT NULL, "notes" TEXT NULL,
  "duration_minutes" INTEGER NOT NULL,
  "category_id" TEXT NULL REFERENCES categories (id),
  "completed_at" INTEGER NULL,
  PRIMARY KEY ("id"))''',
  '''
CREATE TABLE "habits" (
  "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "deleted_at" INTEGER NULL,
  "dirty" INTEGER NOT NULL DEFAULT 1 CHECK ("dirty" IN (0, 1)),
  "id" TEXT NOT NULL, "title" TEXT NOT NULL, "duration_minutes" INTEGER NOT NULL,
  "rrule" TEXT NOT NULL, "default_time_minutes" INTEGER NULL,
  "category_id" TEXT NULL REFERENCES categories (id),
  "active" INTEGER NOT NULL DEFAULT 1 CHECK ("active" IN (0, 1)),
  PRIMARY KEY ("id"))''',
  '''
CREATE TABLE "habit_occurrences" (
  "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "deleted_at" INTEGER NULL,
  "dirty" INTEGER NOT NULL DEFAULT 1 CHECK ("dirty" IN (0, 1)),
  "id" TEXT NOT NULL, "habit_id" TEXT NOT NULL REFERENCES habits (id),
  "occurrence_date" TEXT NOT NULL, "status" TEXT NOT NULL DEFAULT 'pending',
  "completed_at" INTEGER NULL,
  PRIMARY KEY ("id"), UNIQUE ("habit_id", "occurrence_date"))''',
  '''
CREATE TABLE "scheduled_blocks" (
  "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
  "deleted_at" INTEGER NULL,
  "dirty" INTEGER NOT NULL DEFAULT 1 CHECK ("dirty" IN (0, 1)),
  "id" TEXT NOT NULL, "source" TEXT NOT NULL,
  "todo_id" TEXT NULL REFERENCES todos (id),
  "habit_occurrence_id" TEXT NULL REFERENCES habit_occurrences (id),
  "title" TEXT NOT NULL, "start_utc" INTEGER NOT NULL, "end_utc" INTEGER NOT NULL,
  "local_date" TEXT NOT NULL, "google_event_id" TEXT NULL,
  "google_calendar_id" TEXT NULL,
  PRIMARY KEY ("id"),
  CHECK (todo_id IS NULL OR habit_occurrence_id IS NULL),
  CHECK (source <> 'google' OR (todo_id IS NULL AND habit_occurrence_id IS NULL)),
  CHECK (source <> 'local' OR (todo_id IS NOT NULL OR habit_occurrence_id IS NOT NULL)),
  CHECK (end_utc > start_utc))''',
  '''
CREATE TABLE "blocking_rules" (
  "id" TEXT NOT NULL, "package_name" TEXT NOT NULL, "quota_minutes" INTEGER NOT NULL,
  "window" TEXT NOT NULL,
  "enabled" INTEGER NOT NULL DEFAULT 1 CHECK ("enabled" IN (0, 1)),
  PRIMARY KEY ("id"), UNIQUE ("package_name", "window"))''',
  '''
CREATE TABLE "app_usage_samples" (
  "id" TEXT NOT NULL, "package_name" TEXT NOT NULL,
  "window_start_utc" INTEGER NOT NULL,
  "foreground_seconds" INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY ("id"))''',
  'CREATE INDEX idx_todos_category ON todos (category_id)',
  'CREATE INDEX idx_habits_category ON habits (category_id)',
  'CREATE INDEX idx_occ_habit_date ON habit_occurrences (habit_id, occurrence_date)',
  'CREATE INDEX idx_blocks_local_date ON scheduled_blocks (local_date)',
  'CREATE INDEX idx_blocks_google_event ON scheduled_blocks (google_event_id)',
  'CREATE INDEX idx_usage_pkg_window ON app_usage_samples (package_name, window_start_utc)',
];

/// A v1 database holding one habit, one occurrence and one scheduled block —
/// so the migration is exercised against real rows, not an empty file.
const _v1Data = [
  '''
INSERT INTO habits (id, title, duration_minutes, rrule, default_time_minutes)
VALUES ('h1', 'Meditate', 20, 'FREQ=DAILY', 480)''',
  '''
INSERT INTO habit_occurrences (id, habit_id, occurrence_date)
VALUES ('o1', 'h1', '2026-08-02')''',
  '''
INSERT INTO scheduled_blocks (id, source, habit_occurrence_id, title,
  start_utc, end_utc, local_date)
VALUES ('b1', 'local', 'o1', 'Meditate',
  CAST(strftime('%s', '2026-08-02T08:00:00Z') AS INTEGER),
  CAST(strftime('%s', '2026-08-02T08:20:00Z') AS INTEGER),
  '2026-08-02')''',
];

AppDatabase _openV1Database() {
  return AppDatabase(
    NativeDatabase.memory(
      setup: (raw) {
        for (final statement in [..._v1Schema, ..._v1Data]) {
          raw.execute(statement);
        }
        raw.execute('PRAGMA user_version = 1');
      },
    ),
  );
}

void main() {
  // The last test compares a migrated database against a fresh one. Drift warns
  // when two AppDatabase instances exist, because sharing one QueryExecutor
  // races — but these hold separate in-memory executors, so there is nothing to
  // race. Left on, the warning buries real ones in the test output.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  test('upgrades a populated v1 database to v2 without losing data', () async {
    final db = _openV1Database();

    // Forces the migration; drift opens lazily.
    final habits = await db.select(db.habits).get();

    expect(db.schemaVersion, 2);
    expect(habits, hasLength(1));
    expect(habits.single.title, 'Meditate');
    expect(habits.single.defaultTimeMinutes, 480);
    // Added by v2, unset on existing rows.
    expect(habits.single.googleEventId, null);
    expect(habits.single.googleSyncedAt, null);

    await db.close();
  });

  test('existing blocks stay visible on the grid after the upgrade', () async {
    final db = _openV1Database();

    // watchDay filters on is_all_day. If the new column had defaulted to true
    // — or to NULL, which the filter would never match — every block already
    // on a user's device would silently vanish from the calendar.
    final blocks = await db.watchDay('2026-08-02').first;
    expect(blocks, hasLength(1));
    expect(blocks.single.title, 'Meditate');
    expect(blocks.single.isAllDay, isFalse);

    expect(await db.watchAllDayEvents('2026-08-02').first, isEmpty);

    await db.close();
  });

  test('the v2 local_settings table is created and usable', () async {
    final db = _openV1Database();

    expect(await db.readSetting('google_sync_token'), null);

    await db.writeSetting('google_sync_token', 'token-1');
    expect(await db.readSetting('google_sync_token'), 'token-1');

    // Upsert, not a duplicate-key failure.
    await db.writeSetting('google_sync_token', 'token-2');
    expect(await db.readSetting('google_sync_token'), 'token-2');

    await db.deleteSetting('google_sync_token');
    expect(await db.readSetting('google_sync_token'), null);

    await db.close();
  });

  test('a fresh v2 database and an upgraded one agree on shape', () async {
    Future<Set<String>> columnsOf(AppDatabase db, String table) async {
      final rows = await db.customSelect('PRAGMA table_info($table)').get();
      return {for (final r in rows) r.read<String>('name')};
    }

    final upgraded = _openV1Database();
    final fresh = AppDatabase(NativeDatabase.memory());

    for (final table in const [
      'habits',
      'scheduled_blocks',
      'local_settings',
    ]) {
      expect(
        await columnsOf(upgraded, table),
        await columnsOf(fresh, table),
        reason: '$table differs between a migrated and a fresh database',
      );
    }

    await upgraded.close();
    await fresh.close();
  });
}
