-- Homeyo (iOS): watched history and Home catalog settings, project "homeyo" (ublxhppdzyxqdzuwqpke).
-- Run once in Supabase > SQL Editor, after 20261205010000_homeyo_library.sql.
-- Safe to re-run (IF NOT EXISTS / DROP POLICY IF EXISTS).
--
-- What the app uses:
--   * watched_items: movies and episodes marked with "Mark as watched" on a
--     details screen (or finished in the player), per account. item_key is
--     the content id for a movie and "<show id>:<season>:<episode>" for an
--     episode, so one row per movie / episode.
--   * home_catalog_settings: one row per account with the Home catalog
--     order, the catalogs switched off on Home, and the This Week switch
--     (Settings > Home).
-- Same row-level security as the earlier migrations: own rows only.

create table if not exists public.watched_items (
  user_id      uuid not null references auth.users (id) on delete cascade,
  item_key     text not null,        -- tt0133093 | tt0903747:1:5
  content_id   text not null,        -- the movie's or the show's id
  content_type text not null,        -- movie | series | …
  title        text not null default '',
  season       integer,              -- null for a movie
  episode      integer,              -- null for a movie
  watched_at   timestamptz not null default now(),
  primary key (user_id, item_key)
);

create index if not exists watched_items_content_idx
  on public.watched_items (user_id, content_id);

alter table public.watched_items enable row level security;

drop policy if exists "watched_items: own rows" on public.watched_items;
create policy "watched_items: own rows" on public.watched_items
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.watched_items to authenticated;
revoke all on public.watched_items from anon;

create table if not exists public.home_catalog_settings (
  user_id        uuid primary key references auth.users (id) on delete cascade,
  order_keys     text[] not null default '{}',  -- "<addon url>|<type>|<catalog id>"
  disabled_keys  text[] not null default '{}',
  show_this_week boolean not null default true,
  updated_at     timestamptz not null default now()
);

alter table public.home_catalog_settings enable row level security;

drop policy if exists "home_catalog_settings: own rows" on public.home_catalog_settings;
create policy "home_catalog_settings: own rows" on public.home_catalog_settings
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.home_catalog_settings to authenticated;
revoke all on public.home_catalog_settings from anon;
