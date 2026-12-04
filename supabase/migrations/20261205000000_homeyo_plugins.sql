-- Homeyo (iOS): plugin repository sync, project "homeyo" (ublxhppdzyxqdzuwqpke).
-- Run once in Supabase > SQL Editor, after 20261204000000_homeyo_init.sql.
-- Safe to re-run (IF NOT EXISTS / DROP POLICY IF EXISTS).
--
-- What the app uses:
--   * plugin_repos: the Nuvio plugin repositories (manifest URL, order,
--     name), per account.
--   * plugin_providers: the on/off switch of each provider in those
--     repositories, keyed by repository URL + the provider's manifest id
--     (device-independent).
-- Same row-level security as the first migration: a signed-in user only
-- reads and writes their own rows; the anon key alone sees nothing.

-- ------------------------------------------------------------ plugin_repos
create table if not exists public.plugin_repos (
  user_id    uuid not null references auth.users (id) on delete cascade,
  url        text not null,          -- canonical manifest URL
  position   integer not null default 0,
  name       text,
  updated_at timestamptz not null default now(),
  primary key (user_id, url)
);

alter table public.plugin_repos enable row level security;

drop policy if exists "plugin_repos: own rows" on public.plugin_repos;
create policy "plugin_repos: own rows" on public.plugin_repos
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- -------------------------------------------------------- plugin_providers
create table if not exists public.plugin_providers (
  user_id     uuid not null references auth.users (id) on delete cascade,
  repo_url    text not null,         -- plugin_repos.url
  provider_id text not null,         -- the scraper's "id" in the repo manifest
  enabled     boolean not null default true,
  updated_at  timestamptz not null default now(),
  primary key (user_id, repo_url, provider_id),
  foreign key (user_id, repo_url)
    references public.plugin_repos (user_id, url) on delete cascade
);

alter table public.plugin_providers enable row level security;

drop policy if exists "plugin_providers: own rows" on public.plugin_providers;
create policy "plugin_providers: own rows" on public.plugin_providers
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

-- Table access for signed-in users (RLS above still limits rows).
grant select, insert, update, delete on public.plugin_repos to authenticated;
grant select, insert, update, delete on public.plugin_providers to authenticated;
revoke all on public.plugin_repos, public.plugin_providers from anon;
