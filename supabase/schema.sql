-- Buzzee — Supabase schema.
--
-- Run once by hand in the SQL editor. There is deliberately no migration tool,
-- no Edge Function and no hosted API: Supabase is a sync/backup layer only, and
-- Drift remains the source of truth (see CLAUDE.md).
--
-- Mirrors the five syncable Drift tables. `blocking_rules` and
-- `app_usage_samples` are device-local and deliberately absent.
--
-- Two things that must not drift from the local schema:
--
--   * `local_date` / `occurrence_date` are TEXT, never DATE. The whole point of
--     the invariant is that these never pass through a timezone conversion.
--   * ids are TEXT, holding locally generated UUIDs, so two offline devices can
--     create rows without colliding.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table if not exists categories (
  id           text primary key,
  user_id      uuid not null references auth.users on delete cascade,
  name         text not null,
  palette_key  text not null,
  sort_order   integer not null default 0,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz
);

create table if not exists todos (
  id               text primary key,
  user_id          uuid not null references auth.users on delete cascade,
  title            text not null,
  notes            text,
  duration_minutes integer not null,
  category_id      text references categories on delete set null,
  completed_at     timestamptz,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz
);

create table if not exists habits (
  id                  text primary key,
  user_id             uuid not null references auth.users on delete cascade,
  title               text not null,
  duration_minutes    integer not null,
  rrule               text not null,
  default_time_minutes integer,
  category_id         text references categories on delete set null,
  active              boolean not null default true,
  google_event_id     text,
  google_calendar_id  text,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz
);

create table if not exists habit_occurrences (
  id              text primary key,
  user_id         uuid not null references auth.users on delete cascade,
  habit_id        text not null references habits on delete cascade,
  -- TEXT 'YYYY-MM-DD'. Not a date column: see the note at the top.
  occurrence_date text not null,
  status          text not null default 'pending',
  completed_at    timestamptz,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  unique (habit_id, occurrence_date)
);

create table if not exists scheduled_blocks (
  id                  text primary key,
  user_id             uuid not null references auth.users on delete cascade,
  source              text not null,
  todo_id             text references todos on delete cascade,
  habit_occurrence_id text references habit_occurrences on delete cascade,
  title               text not null,
  start_utc           timestamptz not null,
  end_utc             timestamptz not null,
  -- TEXT 'YYYY-MM-DD', as above.
  local_date          text not null,
  google_event_id     text,
  google_calendar_id  text,
  is_all_day          boolean not null default false,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  deleted_at          timestamptz,
  -- The same load-bearing constraints as the local schema. Kept so a bug in
  -- the pusher is rejected here rather than silently replicated.
  constraint scheduled_blocks_one_owner
    check (todo_id is null or habit_occurrence_id is null),
  constraint scheduled_blocks_google_has_no_owner
    check (source <> 'google' or (todo_id is null and habit_occurrence_id is null)),
  constraint scheduled_blocks_local_has_owner
    check (source <> 'local' or (todo_id is not null or habit_occurrence_id is not null)),
  constraint scheduled_blocks_ends_after_start check (end_utc > start_utc)
);

-- ---------------------------------------------------------------------------
-- Pull indexes
--
-- Every pull is "give me rows changed since my watermark", so each table is
-- indexed on (user_id, updated_at).
-- ---------------------------------------------------------------------------

create index if not exists categories_sync_idx        on categories (user_id, updated_at);
create index if not exists todos_sync_idx             on todos (user_id, updated_at);
create index if not exists habits_sync_idx            on habits (user_id, updated_at);
create index if not exists habit_occurrences_sync_idx on habit_occurrences (user_id, updated_at);
create index if not exists scheduled_blocks_sync_idx  on scheduled_blocks (user_id, updated_at);

-- ---------------------------------------------------------------------------
-- Row-level security
--
-- The anon key shipped in the app grants nothing on its own; these policies are
-- what make that safe. Without them the anon key would read everyone's data.
-- ---------------------------------------------------------------------------

alter table categories        enable row level security;
alter table todos             enable row level security;
alter table habits            enable row level security;
alter table habit_occurrences enable row level security;
alter table scheduled_blocks  enable row level security;

do $$
declare
  t text;
begin
  foreach t in array array[
    'categories', 'todos', 'habits', 'habit_occurrences', 'scheduled_blocks'
  ] loop
    execute format('drop policy if exists %I_owner on %I', t, t);
    execute format(
      'create policy %I_owner on %I for all
         using (auth.uid() = user_id)
         with check (auth.uid() = user_id)',
      t, t
    );
  end loop;
end $$;
