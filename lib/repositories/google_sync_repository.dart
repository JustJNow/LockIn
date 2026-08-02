import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../data/database.dart';
import '../services/google/google_event_mapper.dart';

/// A habit joined with what the pusher needs to mirror it to Google.
class PendingHabit {
  const PendingHabit(this.habit, this.firstOccurrenceDate);

  final Habit habit;

  /// The habit's earliest live occurrence, which anchors the recurring event's
  /// series start. Null when it has none, in which case there is nothing to
  /// mirror — an RRULE needs a concrete first instance to recur from.
  final String? firstOccurrenceDate;
}

/// Every Drift read and write the Google sync layer performs.
///
/// Split out from the feature repositories because it operates on columns
/// (`googleSyncedAt`, `googleEventId`) that the rest of the app never touches,
/// and because it must write them *without* bumping `updatedAt` — see
/// [markBlockSynced].
class GoogleSyncRepository {
  GoogleSyncRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  // -- Echo suppression ------------------------------------------------------

  /// Google event ids this app created, across both blocks and habit masters.
  ///
  /// The pull filters against this. Without it, every event we push comes
  /// straight back as a "new" read-only Google block sitting on top of the
  /// local one.
  Future<Set<String>> ownedGoogleEventIds() async {
    final blockRows = await (_db.selectOnly(_db.scheduledBlocks)
          ..addColumns([_db.scheduledBlocks.googleEventId])
          ..where(_db.scheduledBlocks.googleEventId.isNotNull() &
              _db.scheduledBlocks.source.equalsValue(BlockSource.local)))
        .get();

    final habitRows = await (_db.selectOnly(_db.habits)
          ..addColumns([_db.habits.googleEventId])
          ..where(_db.habits.googleEventId.isNotNull()))
        .get();

    return {
      for (final r in blockRows) r.read(_db.scheduledBlocks.googleEventId)!,
      for (final r in habitRows) r.read(_db.habits.googleEventId)!,
    };
  }

  // -- Pull ------------------------------------------------------------------

  /// Makes the local mirror of one Google event match [rows] exactly.
  ///
  /// Rows are keyed on `(googleEventId, localDate)` rather than the id alone,
  /// because a multi-day event is stored as one row per day. Days the event no
  /// longer covers — someone shortened a trip — are tombstoned, so shrinking
  /// works as well as growing.
  Future<void> applyPulledEvent(
    String eventId,
    List<GoogleBlockRow> rows,
  ) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.scheduledBlocks)
            ..where((b) =>
                b.googleEventId.equals(eventId) &
                b.source.equalsValue(BlockSource.google)))
          .get();
      final byDate = {for (final b in existing) b.localDate: b};
      final now = DateTime.now().toUtc();

      for (final row in rows) {
        final match = byDate.remove(row.localDate);
        if (match == null) {
          await _db.into(_db.scheduledBlocks).insert(
                ScheduledBlocksCompanion.insert(
                  id: _uuid.v4(),
                  source: BlockSource.google,
                  title: row.title,
                  startUtc: row.startUtc,
                  endUtc: row.endUtc,
                  localDate: row.localDate,
                  googleEventId: Value(row.googleEventId),
                  googleCalendarId: Value(row.googleCalendarId),
                  isAllDay: Value(row.isAllDay),
                  // Mirrors of upstream events are not local changes, so they
                  // must never enter the Supabase or Google push queues.
                  dirty: const Value(false),
                  googleSyncedAt: Value(now),
                ),
              );
        } else {
          await (_db.update(_db.scheduledBlocks)
                ..where((b) => b.id.equals(match.id)))
              .write(
            ScheduledBlocksCompanion(
              title: Value(row.title),
              startUtc: Value(row.startUtc),
              endUtc: Value(row.endUtc),
              isAllDay: Value(row.isAllDay),
              googleCalendarId: Value(row.googleCalendarId),
              // Revives a row tombstoned by an earlier delete that was undone.
              deletedAt: const Value(null),
              updatedAt: Value(now),
              dirty: const Value(false),
              googleSyncedAt: Value(now),
            ),
          );
        }
      }

      for (final orphan in byDate.values) {
        if (orphan.deletedAt != null) continue;
        await _tombstone(orphan.id, now);
      }
    });
  }

  /// Tombstones every mirrored row for an event deleted upstream.
  Future<void> tombstoneGoogleEvent(String eventId) async {
    final now = DateTime.now().toUtc();
    await (_db.update(_db.scheduledBlocks)
          ..where((b) =>
              b.googleEventId.equals(eventId) &
              b.source.equalsValue(BlockSource.google) &
              b.deletedAt.isNull()))
        .write(
      ScheduledBlocksCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(false),
        googleSyncedAt: Value(now),
      ),
    );
  }

  Future<void> _tombstone(String blockId, DateTime now) {
    return (_db.update(_db.scheduledBlocks)..where((b) => b.id.equals(blockId)))
        .write(
      ScheduledBlocksCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        dirty: const Value(false),
        googleSyncedAt: Value(now),
      ),
    );
  }

  // -- Push selection --------------------------------------------------------

  /// Habits whose Google mirror is behind the local row.
  ///
  /// The predicate `googleSyncedAt IS NULL OR updatedAt > googleSyncedAt`
  /// covers creates, edits, deactivations and tombstones in one go, and is
  /// deliberately independent of `dirty`, which belongs to Supabase.
  Future<List<PendingHabit>> pendingHabits() async {
    final habits = await (_db.select(_db.habits)
          ..where((h) =>
              h.googleSyncedAt.isNull() |
              h.updatedAt.isBiggerThan(h.googleSyncedAt)))
        .get();
    if (habits.isEmpty) return const [];

    return [
      for (final habit in habits)
        PendingHabit(habit, await _firstOccurrence(habit.id)),
    ];
  }

  Future<String?> _firstOccurrence(String habitId) async {
    final row = await (_db.select(_db.habitOccurrences)
          ..where((o) =>
              o.habitId.equals(habitId) &
              o.deletedAt.isNull() &
              o.status.equalsValue(OccurrenceStatus.skipped).not())
          ..orderBy([(o) => OrderingTerm.asc(o.occurrenceDate)])
          ..limit(1))
        .getSingleOrNull();
    return row?.occurrenceDate;
  }

  /// Locally-owned blocks whose Google mirror is behind. Google-sourced blocks
  /// are excluded: pushing a mirror back upstream is how echo loops start.
  Future<List<ScheduledBlock>> pendingBlocks() {
    return (_db.select(_db.scheduledBlocks)
          ..where((b) =>
              b.source.equalsValue(BlockSource.local) &
              (b.googleSyncedAt.isNull() |
                  b.updatedAt.isBiggerThan(b.googleSyncedAt)))
          ..orderBy([(b) => OrderingTerm.asc(b.startUtc)]))
        .get();
  }

  /// Live count of rows waiting to be pushed — drives the debounced pusher.
  Stream<int> watchPendingCount() {
    final blocks = _db.selectOnly(_db.scheduledBlocks)
      ..addColumns([_db.scheduledBlocks.id.count()])
      ..where(_db.scheduledBlocks.source.equalsValue(BlockSource.local) &
          (_db.scheduledBlocks.googleSyncedAt.isNull() |
              _db.scheduledBlocks.updatedAt
                  .isBiggerThan(_db.scheduledBlocks.googleSyncedAt)));

    return blocks
        .map((row) => row.read(_db.scheduledBlocks.id.count()) ?? 0)
        .watchSingle();
  }

  Future<Habit?> habitForOccurrence(String occurrenceId) async {
    final query = _db.select(_db.habitOccurrences).join([
      innerJoin(_db.habits, _db.habits.id.equalsExp(_db.habitOccurrences.habitId)),
    ])
      ..where(_db.habitOccurrences.id.equals(occurrenceId))
      ..limit(1);

    final row = await query.getSingleOrNull();
    return row?.readTable(_db.habits);
  }

  Future<HabitOccurrence?> occurrence(String occurrenceId) {
    return (_db.select(_db.habitOccurrences)
          ..where((o) => o.id.equals(occurrenceId)))
        .getSingleOrNull();
  }

  // -- Push write-back -------------------------------------------------------

  /// Records that a block now matches Google.
  ///
  /// Writes only the Google columns. Touching `updatedAt` here would push the
  /// watermark behind the row again on the very next pass and loop forever.
  /// [syncedAt] is the `updatedAt` observed when the row was selected, not
  /// `now()` — so an edit made while the network call was in flight is still
  /// seen as pending.
  Future<void> markBlockSynced(
    String blockId,
    DateTime syncedAt, {
    String? googleEventId,
    String? googleCalendarId,
  }) {
    return (_db.update(_db.scheduledBlocks)..where((b) => b.id.equals(blockId)))
        .write(
      ScheduledBlocksCompanion(
        googleSyncedAt: Value(syncedAt),
        googleEventId:
            googleEventId == null ? const Value.absent() : Value(googleEventId),
        googleCalendarId: googleCalendarId == null
            ? const Value.absent()
            : Value(googleCalendarId),
      ),
    );
  }

  Future<void> clearBlockGoogleEvent(String blockId, DateTime syncedAt) {
    return (_db.update(_db.scheduledBlocks)..where((b) => b.id.equals(blockId)))
        .write(
      ScheduledBlocksCompanion(
        googleEventId: const Value(null),
        googleCalendarId: const Value(null),
        googleSyncedAt: Value(syncedAt),
      ),
    );
  }

  /// Same contract as [markBlockSynced], for a habit's recurring master.
  Future<void> markHabitSynced(
    String habitId,
    DateTime syncedAt, {
    String? googleEventId,
    String? googleCalendarId,
    bool clearEvent = false,
  }) {
    return (_db.update(_db.habits)..where((h) => h.id.equals(habitId))).write(
      HabitsCompanion(
        googleSyncedAt: Value(syncedAt),
        googleEventId: clearEvent
            ? const Value(null)
            : (googleEventId == null
                ? const Value.absent()
                : Value(googleEventId)),
        googleCalendarId: clearEvent
            ? const Value(null)
            : (googleCalendarId == null
                ? const Value.absent()
                : Value(googleCalendarId)),
      ),
    );
  }

  /// Forgets every Google id and watermark, so a reconnect re-pushes from
  /// scratch instead of patching events the new account cannot see.
  Future<void> resetGoogleState() async {
    final now = DateTime.now().toUtc();
    await _db.transaction(() async {
      // Tombstoned, not deleted: scheduled_blocks is a syncable table, and a
      // hard delete would never propagate to another device.
      await (_db.update(_db.scheduledBlocks)
            ..where((b) =>
                b.source.equalsValue(BlockSource.google) &
                b.deletedAt.isNull()))
          .write(
        ScheduledBlocksCompanion(
          deletedAt: Value(now),
          updatedAt: Value(now),
          dirty: const Value(false),
        ),
      );
      await _db.update(_db.scheduledBlocks).write(
            const ScheduledBlocksCompanion(
              googleEventId: Value(null),
              googleCalendarId: Value(null),
              googleSyncedAt: Value(null),
            ),
          );
      await _db.update(_db.habits).write(
            const HabitsCompanion(
              googleEventId: Value(null),
              googleCalendarId: Value(null),
              googleSyncedAt: Value(null),
            ),
          );
    });
  }
}
