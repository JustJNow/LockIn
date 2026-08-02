# Productivity app

A personal Flutter productivity app: todos and habits that can be dragged onto a
calendar, streak-based habit gamification, and a native app blocker with hourly
quotas.

Single-user, sideloaded, no budget. Not shipping to the Play Store.

---

## Stack

| Layer | Choice |
| --- | --- |
| Client | Flutter (Dart) |
| Local DB | Drift / SQLite — **source of truth** |
| Remote | Supabase (Postgres, Auth, Realtime) — sync/backup layer only |
| Calendar | Google Calendar API, client-side OAuth |
| Blocker | Native Kotlin behind a Flutter platform channel |

**Android only.** iOS is out of scope: the blocker's iOS equivalent
(FamilyControls / ScreenTime) needs a special Apple entitlement, and free-tier
iOS signing expires every 7 days.

**No custom API server.** There is deliberately no Dart Frog backend. If server
logic becomes unavoidable, reach for a Supabase Edge Function or a Postgres
function first. Do not introduce a hosted API layer without discussing it.

---

## Architecture

Local-first. The app must be fully functional with no network.

```
Flutter UI ──┐
             ├──> Drift / SQLite (source of truth) ──> Supabase (sync)
Kotlin       │                                    └──> Google Calendar API
blocker    ──┘
```

- All reads go through Drift. Never call Supabase or Google directly from a widget.
- Writes go to Drift first, then sync outward in the background.
- The UI subscribes to Drift streams (`.watch()`), so writes propagate to the
  view automatically. Do not add manual refresh calls.
- The blocker module writes only to the local-only tables and never touches
  Supabase.

---

## Domain model

Full schema lives in `lib/data/database.dart`. Summary:

| Table | Purpose | Synced |
| --- | --- | --- |
| `categories` | User groupings (Food, Fitness, Tech, House). Colour source. | Yes |
| `todos` | One-shot tasks. Duration known even when unscheduled. | Yes |
| `habits` | Recurring templates with an RRULE. Never scheduled directly. | Yes |
| `habit_occurrences` | One habit instance on one local date. Checkbox + streak unit. | Yes |
| `scheduled_blocks` | Everything on the calendar grid, incl. read-only Google events. | Yes |
| `blocking_rules` | Per-app quota rules. | **No — local only** |
| `app_usage_samples` | Foreground-time samples from the native module. | **No — local only** |

### Invariants — do not "optimise" these

Each of these is a deliberate decision with a failure mode behind it.

- **Streaks are always derived** from `habit_occurrences`. Never add a stored
  `current_streak` column — it drifts out of sync with reality and is miserable
  to debug.
- **`local_date` and `occurrence_date` are ISO `'YYYY-MM-DD'` TEXT**, never
  `DateTime`. Prevents DST and timezone changes silently moving items to the
  wrong day. Text also sorts and range-compares correctly.
- **Never hard-delete a syncable row.** Set `deleted_at`. Without tombstones,
  deletions never propagate to another device.
- **Deleting a category nulls `category_id` on its todos and habits** — in one
  transaction, alongside the category's own tombstone. Never cascade; that
  destroys user data. Detached items reappear as unassigned.
- **Categories store a `palette_key`, not a hex colour.** One key resolves to
  light/dark pairs of fill and accent tones via a Dart palette map. Arbitrary
  user colours can't produce a legible pair in both themes.
- **"Unscheduled" is the absence of a `scheduled_blocks` row.** Never add an
  `is_scheduled` boolean; it will disagree with the join.
- **The `scheduled_blocks` CHECK constraints are load-bearing.** At most one of
  `todo_id` / `habit_occurrence_id` is set; `source='google'` implies both null;
  `source='local'` implies one is set. Don't drop them to make a write pass.
- **`PRAGMA foreign_keys = ON`** in `beforeOpen`. SQLite ignores FKs otherwise.

---

## Screens

Three tabs: **Home**, **Calendar**, **Blocker**.

### Home — today at a glance

- `Scheduled` section: today's blocks in time order, each with a checkbox,
  title, time range, and a category-coloured accent.
- `Unscheduled` section: incomplete todos with no block, showing duration.
- Habit occurrences appear inline in `Scheduled` with their streak count.
- `+ Add Todo` button opens the creation flow.
- Read/review surface only. **No drag-and-drop here.**

### Calendar — the scheduling surface

- Weekday strip (Mo–Su) acts as a **date picker**, not a 7-column grid. Seven
  columns on a ~380px phone gives ~48px each and truncates every title. The grid
  below shows **one day**; swipe left/right to change day. Three days is the
  absolute maximum if multi-day is ever added.
- Time gutter on the left, 30-minute rows.
- **Unscheduled todos live in a collapsible tray at the bottom of this screen.**
  A drag gesture cannot survive a tab switch, so the tray must be on the same
  screen as the grid.
- Three visual treatments, which must stay distinguishable:
  | Block | Fill | Border | Draggable |
  | --- | --- | --- | --- |
  | Categorised local | category fill | category accent | yes |
  | Unassigned local | neutral | solid accent | yes |
  | Google event | muted | none | **no** |

### Blocker

- List of `blocking_rules` with per-app quota and window.
- Permission status and prompts (see App blocker below).
- Today's usage per tracked app.

---

## Features

### Todos

- Fields: title, optional notes, `duration_minutes` (**required at creation**),
  optional category.
- Duration being known while unscheduled is what lets a drop onto the grid need
  only a start time — the block height is already determined. Do not make it
  optional.
- Completing a todo sets `completed_at`. It stays on the grid, struck through.

### Habits and streaks

- A habit is a template: title, duration, RRULE (RFC 5545), optional default
  time, optional category.
- Occurrences are **materialised** for a rolling ~60-day window on app open, not
  computed from the RRULE at query time. This makes rescheduling a single
  instance a plain row update rather than a recurrence-exception mechanism.
- A habit with a `default_time_minutes` has its upcoming occurrences pre-placed
  on the grid; one without keeps landing in the tray. Auto-placement skips any
  occurrence that has ever had a block, **tombstones included** — otherwise
  every occurrence dragged back to the tray reappears at the next app open.
- `status`: `pending` | `done` | `skipped`.
- Streak rules:
  - Walk occurrence rows backwards by date. Because occurrences come from the
    RRULE, consecutive rows *are* the schedule — a Mon/Wed/Fri habit does not
    break on Tuesday, because no Tuesday row exists.
  - `skipped` is excused and passes through without breaking or incrementing.
  - Today still `pending` passes through — the day isn't over.
  - A past `pending` ends the streak.
- Use the `rrule` package on pub.dev for parsing and instance generation.

### Categories

- User-created: name, `palette_key`, `sort_order`.
- Nullable FK from both `todos` and `habits`. Null = unassigned; there is no
  sentinel "Uncategorised" row.
- Assigned in the creation flow or left unassigned.
- Offer 8–12 curated palette options in the picker. No arbitrary colour wheel.
- Category colour drives calendar block styling and home-screen accents.
- Per-category time reporting (`minutesByCategory`) falls out of the model for
  free — every block has a duration and, transitively, a category.

### Google Calendar

- Client-side OAuth via `google_sign_in` with the `calendar.events` scope, plus
  the `googleapis` package. **No server component.**
- Two-way, but pull is by **polling** — on app open and pull-to-refresh. Push
  notifications would need a public HTTPS webhook, which we don't have.
- Scheduling a todo creates an event; store the returned `google_event_id` on
  the block so edits and deletes can follow it.
- Recurring habits map to a **single recurring event with an RRULE**, not N
  individual events.
- **External Google events must render on the grid as read-only blocks.**
  Without them the user will drop a todo on top of an existing meeting. This is
  why the integration is two-way from day one rather than write-only.

#### As built (phase 4)

Code lives in `lib/services/google/` plus `lib/repositories/google_sync_repository.dart`.
Decisions worth not relitigating:

- **Credentials.** `env.json` (gitignored) holds `WEB_CLIENT_ID` only — the
  *web* OAuth client, passed as `serverClientId`. Android clients are matched
  implicitly by package name plus signing SHA-1 and are never named in Dart. No
  client secret belongs in the app.
- **Echo suppression is the load-bearing part.** Pulls use `singleEvents: true`,
  so our own pushes come back, and each habit's recurring master comes back
  expanded into instances carrying `recurringEventId`. Both are filtered against
  the set of locally-owned event ids. Miss either and every block doubles.
- **One row per local day.** Multi-day and midnight-crossing events are split
  into per-day segments clamped to day bounds, all sharing one
  `google_event_id`. Mirror rows are therefore keyed on
  `(google_event_id, local_date)`, never the id alone.
- **All-day events go in a strip above the grid**, not on it — a 24-hour block
  would blanket the column and make the day undroppable.
- **`google_synced_at` is the push watermark, deliberately separate from
  `dirty`.** `dirty` belongs to Supabase; if Google cleared it, changes pushed
  to Google would never reach Supabase. Writing the watermark must never bump
  `updated_at`, or the pusher loops on the same row forever.
- **Refresh is an app-bar button, not pull-to-refresh.** The grid is already a
  scroll view inside a whole-grid `DragTarget` inside the day-swipe detector; a
  fourth vertical gesture competes with drag-to-schedule. Same polling trigger.
- **A habit earns a recurring event only once it has a `default_time_minutes`.**
  Occurrences the user has moved or skipped become instance exceptions
  (`events.instances` then patch/cancel), never edits to the series. Habits with
  no default time push their blocks as standalone events, like todos.
- **Recurring writes carry the calendar's IANA `timeZone`**, read once from
  `calendars.get('primary')` and cached in `local_settings`. Without it Google
  evaluates the RRULE in UTC and an 08:00 habit slides an hour at DST.

### Supabase sync (phase 5)

Backup and multi-device, not a backend. Code in `lib/services/supabase/` plus
`lib/repositories/supabase_sync_repository.dart`; server DDL in
`supabase/schema.sql`, run **once by hand** in the SQL editor — no migration
tool, no Edge Functions, consistent with the no-backend rule.

- **No local schema change.** `dirty`, `updated_at`, `deleted_at` tombstones and
  `local_settings` already existed. `user_id` is attached at push time from the
  session and never stored locally, so RLS scopes reads automatically.
- **Auth is email + password**, `supabase_flutter`. `env.json` gains
  `SUPABASE_URL` and `SUPABASE_ANON_KEY` (the anon and publishable keys are the
  same value; `Supabase.initialize` now takes `publishableKey`). The anon key is
  safe to ship *because* every table is behind RLS — that is what makes the
  policies load-bearing rather than decorative.
- **Clearing `dirty` after a push is a compare-and-swap**
  (`WHERE id = ? AND updated_at = ?`). If the user edits a row while its upload
  is in flight, the swap misses and the row stays queued. Clearing it
  unconditionally is precisely how that edit disappears forever.
- **Pull is last-write-wins on `updated_at`**, per-table watermarks in
  `local_settings`, and pulled rows land with `dirty = 0` so they don't bounce
  straight back.
- **Table order is load-bearing.** `PRAGMA foreign_keys = ON` locally, so both
  directions run categories → todos → habits → habit_occurrences →
  scheduled_blocks. One ordered `syncTables` list drives both, generically —
  five hand-written pairs is how the tables quietly diverge.
- **`local_date` / `occurrence_date` are `text` in Postgres too**, never `date`.
  The invariant is that they never pass through a timezone.
- Signing in as a *different* account clears the watermarks and marks every row
  dirty, so the new account gets a full upload instead of nothing.

**Known limit, documented not solved:** `updated_at` is device clock time, so
two devices with skewed clocks can pick the wrong winner. Irrelevant at one
device; a real fix needs server-assigned versions. Realtime is deliberately out
— polling on open plus push-on-change is enough for one device.

### App blocker

Native Kotlin behind a platform channel. There is **no Flutter package for this**
— it cannot be done in Dart.

- Android has no official "block an app" API. Approach: a foreground service
  polls `UsageStatsManager` for the current foreground app and, when a quota is
  exhausted, raises a full-screen overlay via `SYSTEM_ALERT_WINDOW`. An
  `AccessibilityService` is the more reliable alternative.
- Play Store policy heavily restricts `AccessibilityService` for
  non-accessibility use — **irrelevant here**, since we sideload.
- Permissions, all granted via system Settings rather than runtime dialogs:
  - `PACKAGE_USAGE_STATS`
  - `SYSTEM_ALERT_WINDOW` (overlay)
  - Battery optimisation exemption — without it Doze kills the service and the
    blocker silently stops working
  - Declare the foreground service type (Android 14+)
- Quota logic is ours. Android's Digital Wellbeing timers are daily-only and not
  programmatically accessible. Default target: **10 minutes of Instagram per
  clock hour.**
- Prune `app_usage_samples` older than a few days.

#### As built (phase 6)

Kotlin in `android/app/src/main/kotlin/.../blocker/`, Dart in
`lib/features/blocker/` + `lib/services/blocker/`. Verified on the emulator
including a full reboot.

- **Native never opens SQLite.** The service must enforce quotas while no Dart
  isolate exists. Drift stays the source of truth for `blocking_rules`; every
  mutation re-pushes the *whole* set over the channel into a `SharedPreferences`
  cache (so a dropped message self-heals), and usage accrues natively and is
  drained back into `app_usage_samples` on app resume.
- **`AccessibilityService`, not a polling foreground service.** It is
  event-driven and already system-bound, so it hosts the ticker and overlay
  itself. That removed the need for `FOREGROUND_SERVICE`,
  `FOREGROUND_SERVICE_SPECIAL_USE` and `POST_NOTIFICATIONS` entirely. Declared
  `canRetrieveWindowContent="false"` with only `typeWindowStateChanged`.
- **Permissions are just four**, all Settings flips: `PACKAGE_USAGE_STATS`,
  `SYSTEM_ALERT_WINDOW`, `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, and
  `BIND_ACCESSIBILITY_SERVICE` on the service. App listing uses a `<queries>`
  LAUNCHER filter, **not** `QUERY_ALL_PACKAGES`.
- **`minSdk` is 26**, not Flutter's 24 — `TYPE_APPLICATION_OVERLAY` and
  `java.time` both need it.
- **Draining keeps the current window's counter.** Clearing it would hand back a
  fresh quota every time Buzzee was opened, which is exactly the move someone
  reaching for Instagram would learn. Callers therefore upsert on
  `(packageName, windowStartUtc)` rather than adding.
- **`UsageReconciler` replays `UsageStatsManager` on service start**, so a
  reboot or a low-memory kill does not reset the hour. Verified: after a reboot
  an over-quota app is blocked immediately.
- **Window boundaries are computed in the local zone**, never by truncating the
  UTC epoch — `+05:30` zones would otherwise reset on the half hour. `QuotaEngine`
  is Android-free and covered by 15 JVM tests (`cd android && ./gradlew test`).
- **The overlay has exactly one escape**, a "Go home" button. An overlay with no
  way out turns a quota into a bricked phone.

**Two Android behaviours worth knowing before debugging this:**

- **Force-stopping Buzzee disables its accessibility service** — Android does
  that deliberately. Blocking then stays off until the service is re-enabled, so
  "force-stop and check it still blocks" is not a valid test.
- **Sideloaded apps hit "Restricted setting"** on Android 13+: accessibility
  cannot be enabled until you allow it via App info → ⋮ → Allow restricted
  settings. Reinstalling the app resets this *and* the service toggle.

---

## Flutter implementation notes

**Drag and drop**

- `LongPressDraggable` for tray chips and existing blocks.
- **One `DragTarget` wrapping the entire grid**, not one per time slot. On drop,
  convert the global offset with `RenderBox.globalToLocal`, divide by the
  pixels-per-minute constant, and round to the nearest 15 minutes. Per-slot
  targets feel notchy and make snap granularity a rebuild.
- **Auto-scroll during drag is required**, not a nicety — without it, times off
  screen are unreachable. `ScrollController` plus a timer that fires while the
  pointer is within ~60px of the top or bottom edge.

**Overlapping blocks**

Cluster intersecting blocks, then divide column width among each cluster. Write
this as a **pure function** taking a list of intervals and returning
left/width fractions, so it can be unit tested without a widget.

**Calendar grid**

Prefer a hand-rolled `Stack` of `Positioned` blocks inside a
`SingleChildScrollView` over a calendar package. We need a custom tray, custom
block rendering, and mixed local/Google sources — bending a package to fit is
likely more work than building it. (`calendar_view` is worth one evaluation
afternoon before committing to this.)

**Reads**

The calendar read model is a `customSelect` returning `CalendarBlock`, not a
Drift `View` — the category arrives via `COALESCE` across two different join
paths, which the view DSL doesn't express cleanly. `readsFrom` preserves
reactivity.

---

## Build order

1. Drift schema, categories, todo CRUD, home screen.
2. Habits, occurrence generation, streak derivation.
3. Calendar grid, tray, drag-and-drop.
4. Google Calendar OAuth, event write, external event read.
5. Supabase sync layer.
6. Native blocker.

**Spike the blocker early**, out of order — a throwaway Kotlin service that just
detects Instagram in the foreground and logs it. An afternoon's work, and it
de-risks the only feature that could turn out to be a wall. Everything else here
is well-trodden.

---

## Commands

```bash
# Codegen — required after any schema change.
# --force-jit is load-bearing on Dart 3.10: build_runner AOT-compiles the build
# script with `dart compile`, which refuses to run once any dependency in the
# graph has a native build hook ("'dart compile' does not support build hooks").
# --delete-conflicting-outputs was removed in build_runner 2.15 and is now a no-op.
dart run build_runner build --force-jit

# Verify
dart analyze && flutter test

# Kotlin unit tests (QuotaEngine). Scoped to :app on purpose — a bare
# `./gradlew test` also tries to test the plugin modules, and that fails when
# the pub cache is on a different drive to the project ("different roots").
cd android && ./gradlew :app:testDebugUnitTest

# Run on connected device
flutter run --dart-define-from-file=env.json

# Release build for daily use (no debug banner, faster)
flutter build apk --release --dart-define-from-file=env.json
```

`env.json` is gitignored; copy `env.example.json` and fill it in. It currently
holds only `WEB_CLIENT_ID` (the Google OAuth *web* client ID, used as
`serverClientId`). Omitting the flag is safe — the app is local-first and simply
hides the Google integration when the value is empty. `flutter test` never needs
it.

Run codegen and `dart analyze` after every schema change and fix what surfaces.
Drift errors compound quickly; a plausible-looking schema whose generated
companions don't compile is the default failure mode.

---

## Working conventions

- Vertical slices, not layers. "Categories: table, CRUD, picker, and home-screen
  accent" is a good unit of work; "implement the database layer" is not.
- Stop and ask before: adding a hosted backend, changing an invariant above,
  adding a dependency with a restrictive licence, or requesting a new Android
  permission.
- Sketches of the original home and calendar screens are in `docs/`. Note that
  they show the unscheduled list on the home tab — superseded by the tray on the
  calendar screen, for the drag-gesture reason above.
