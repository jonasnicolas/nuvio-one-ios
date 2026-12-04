-- Homeyo (iOS) backend schema, project "homeyo" (ublxhppdzyxqdzuwqpke).
-- Run once in Supabase > SQL Editor. Safe to re-run (IF NOT EXISTS / OR REPLACE).
--
-- What the app uses:
--   * Supabase Auth: email sign-up (/auth/v1/signup), password sign-in and
--     refresh (/auth/v1/token).
--   * profiles: one row per account, created automatically on sign-up.
--   * addons: the installed addon list (URL, order, on/off), per account.
--   * watch_progress: Continue Watching positions, per account.
-- Every table is locked with row-level security: a signed-in user can only
-- read and write their own rows; the public anon key alone sees nothing.

-- ---------------------------------------------------------------- profiles
create table if not exists public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  email        text,
  display_name text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

alter table public.profiles enable row level security;

drop policy if exists "profiles: read own" on public.profiles;
create policy "profiles: read own" on public.profiles
  for select to authenticated using ((select auth.uid()) = id);

drop policy if exists "profiles: update own" on public.profiles;
create policy "profiles: update own" on public.profiles
  for update to authenticated using ((select auth.uid()) = id) with check ((select auth.uid()) = id);

-- A profile row for every new account (runs as the table owner).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email)
  values (new.id, new.email)
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ------------------------------------------------------------------ addons
create table if not exists public.addons (
  user_id    uuid not null references auth.users (id) on delete cascade,
  url        text not null,          -- canonical base URL + configured query
  position   integer not null default 0,
  enabled    boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, url)
);

alter table public.addons enable row level security;

drop policy if exists "addons: own rows" on public.addons;
create policy "addons: own rows" on public.addons
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- ---------------------------------------------------------- watch_progress
create table if not exists public.watch_progress (
  user_id      uuid not null references auth.users (id) on delete cascade,
  content_id   text not null,        -- e.g. tt0133093
  content_type text not null,        -- movie | series
  name         text not null,
  poster       text,
  background   text,
  logo         text,
  video_id     text not null,        -- the movie id, or tt…:season:episode
  season       integer,
  episode      integer,
  position_ms  bigint not null default 0,
  duration_ms  bigint not null default 0,
  last_watched timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  primary key (user_id, content_id)
);

create index if not exists watch_progress_recent
  on public.watch_progress (user_id, last_watched desc);

alter table public.watch_progress enable row level security;

drop policy if exists "watch_progress: own rows" on public.watch_progress;
create policy "watch_progress: own rows" on public.watch_progress
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- Table access for signed-in users (RLS above still limits rows).
grant select, update on public.profiles to authenticated;
grant select, insert, update, delete on public.addons to authenticated;
grant select, insert, update, delete on public.watch_progress to authenticated;
revoke all on public.profiles, public.addons, public.watch_progress from anon;
