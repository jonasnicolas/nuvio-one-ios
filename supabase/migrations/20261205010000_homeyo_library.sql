-- Homeyo (iOS): Library sync, project "homeyo" (ublxhppdzyxqdzuwqpke).
-- Run once in Supabase > SQL Editor, after 20261205000000_homeyo_plugins.sql.
-- Safe to re-run (IF NOT EXISTS / DROP POLICY IF EXISTS).
--
-- What the app uses:
--   * library_items: the titles saved with "Add to library" on a details
--     screen, per account (the poster data the Library grid shows, and
--     when each was added for the "Added" sort).
-- Same row-level security as the earlier migrations: own rows only.

create table if not exists public.library_items (
  user_id      uuid not null references auth.users (id) on delete cascade,
  content_id   text not null,        -- e.g. tt0133093
  content_type text not null,        -- movie | series | …
  name         text not null,
  poster       text,
  background   text,
  logo         text,
  description  text,
  release_info text,
  imdb_rating  text,
  genres       text[] not null default '{}',
  added_at     timestamptz not null default now(),
  primary key (user_id, content_type, content_id)
);

alter table public.library_items enable row level security;

drop policy if exists "library_items: own rows" on public.library_items;
create policy "library_items: own rows" on public.library_items
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

grant select, insert, update, delete on public.library_items to authenticated;
revoke all on public.library_items from anon;
