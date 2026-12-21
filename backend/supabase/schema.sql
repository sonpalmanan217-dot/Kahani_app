-- Kahani app schema for Supabase (Postgres), v4.
--
-- HOW TO RUN: Supabase Dashboard > SQL Editor > New query > paste this whole
-- file > Run. Safe to run again at any time: it only creates what is missing
-- and never deletes your content. It upgrades a v3 database in place.
--
-- Who can do what (row level security):
--   * Anyone (publishable key) : read genres, visible series, published episodes/shorts.
--   * Signed-in users          : their own profile, list, progress, likes, entitlement.
--                                (The app signs every device in anonymously, so every
--                                viewer is a "signed-in user" with a user id.)
--   * Admins (table `admins`)  : read and write ALL content, incl. pending rows,
--                                media jobs, publish log and analytics. Owners manage admins.
--   * Service role (servers)   : everything. Used by Edge Functions and Hermes only.
--
-- Field meanings: docs/CONTENT_CONTRACT.md.
-- Make yourself admin: see the bottom of backend/supabase/seed.sql.

create extension if not exists pgcrypto;

-- ================================================================ content tables (v3)
create table if not exists public.genres (
  id          text primary key,                    -- 'mythology', 'suspense', ...
  title       text not null,                       -- Hindi: 'पौराणिक'
  title_en    text not null default '',            -- English: 'Mythology'
  art         text not null default '',            -- tile image URL (9:16)
  sort_order  int  not null default 0
);

create table if not exists public.series (
  id              text primary key,                -- 'mahabharat-untold'
  genre           text not null references public.genres(id),
  title           text not null,                   -- Hindi
  title_en        text not null default '',
  description     text not null default '',
  description_en  text not null default '',
  poster_url      text not null default '',        -- vertical 9:16 jpg/webp
  trailer_url     text not null default '',        -- optional mp4/HLS
  total_episodes  int  not null default 0,         -- planned count; 0 = count published
  app_only        boolean not null default false,  -- "APP ONLY" badge
  new_ep_daily    boolean not null default false,  -- "NEW EP DAILY" badge
  views           bigint not null default 0,
  tags            text[] not null default '{}',
  sort_order      int  not null default 0,
  created_at      timestamptz not null default now()
);

create table if not exists public.episodes (
  id               text primary key,               -- 'mahabharat-untold-09' (used in share links)
  series_id        text not null references public.series(id) on delete cascade,
  episode_number   int  not null,
  title            text not null,
  title_en         text not null default '',
  summary          text not null default '',
  summary_en       text not null default '',
  cliffhanger      text not null default '',
  cliffhanger_en   text not null default '',
  app_code         text unique,                    -- 'K482' (null = none)
  part_label       text not null default '',
  part_label_en    text not null default '',
  access           text not null default 'free' check (access in ('free', 'ad', 'premium')),
  likes            bigint not null default 0,
  video_url        text not null default '',       -- legacy/public mp4 or HLS (demo); '' when media_path is used
  clip_url         text not null default '',
  duration_sec     int  not null default 0,
  poster_url       text not null default '',
  aspect_ratio     real not null default 0.5625,
  tags             text[] not null default '{}',
  publish_at       timestamptz not null default now(),
  status           text not null default 'pending_review'
                   check (status in ('pending_review', 'published', 'rejected')),
  source           text not null default 'hermes',
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint app_code_format check (app_code is null or app_code ~ '^K[0-9]{2,5}$'),
  unique (series_id, episode_number)
);

create table if not exists public.shorts (
  id            text primary key,
  series_id     text not null references public.series(id) on delete cascade,
  episode_id    text references public.episodes(id) on delete set null,
  title         text not null,
  title_en      text not null default '',
  caption       text not null default '',
  caption_en    text not null default '',
  video_url     text not null default '',
  poster_url    text not null default '',
  likes         bigint not null default 0,
  duration_sec  int  not null default 0,
  publish_at    timestamptz not null default now(),
  status        text not null default 'pending_review'
                check (status in ('pending_review', 'published', 'rejected')),
  source        text not null default 'hermes',
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

-- ================================================================ v4 columns (upgrade-safe)
alter table public.genres   add column if not exists created_at timestamptz not null default now();
alter table public.genres   add column if not exists updated_at timestamptz not null default now();

alter table public.series   add column if not exists hidden     boolean not null default false; -- true = only admins see it
alter table public.series   add column if not exists updated_at timestamptz not null default now();
-- true = Premium-only series: every episode needs Premium, ad unlocks never open it.
alter table public.series   add column if not exists exclusive  boolean not null default false;

-- Media on Cloudflare R2 (private, encrypted HLS): 'v/<episodeId>/<ver>/master.m3u8'.
-- Played only through the video-token Edge Function. video_url stays for legacy/demo mp4.
alter table public.episodes add column if not exists media_path       text;
alter table public.episodes add column if not exists media_ver        text;
alter table public.episodes add column if not exists featured         boolean not null default false;
alter table public.episodes add column if not exists todays_pick_date date;     -- Home "Today's pick" for that IST date
alter table public.episodes add column if not exists instagram_part2  boolean not null default false; -- Home "From Instagram · Part 2s"
alter table public.episodes add column if not exists views            bigint not null default 0;
alter table public.episodes alter column video_url set default '';

alter table public.shorts   add column if not exists media_path text;       -- 's/<shortId>/<ver>/master.m3u8'
alter table public.shorts   add column if not exists media_ver  text;
alter table public.shorts   add column if not exists featured   boolean not null default false;
alter table public.shorts   add column if not exists views      bigint not null default 0;
alter table public.shorts   alter column video_url set default '';

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'episodes_media_path_format') then
    alter table public.episodes add constraint episodes_media_path_format
      check (media_path is null or media_path ~ '^v/[A-Za-z0-9_-]+/[A-Za-z0-9._-]+/[A-Za-z0-9._/-]+\.m3u8$');
  end if;
  if not exists (select 1 from pg_constraint where conname = 'shorts_media_path_format') then
    alter table public.shorts add constraint shorts_media_path_format
      check (media_path is null or media_path ~ '^s/[A-Za-z0-9_-]+/[A-Za-z0-9._-]+/[A-Za-z0-9._/-]+\.m3u8$');
  end if;
end $$;

create index if not exists episodes_feed_idx     on public.episodes (status, publish_at desc);
create index if not exists episodes_series_idx   on public.episodes (series_id, episode_number);
create index if not exists episodes_featured_idx on public.episodes (featured) where featured;
create index if not exists episodes_part2_idx    on public.episodes (instagram_part2) where instagram_part2;
-- One "Today's pick" per date (clear the old one before re-using a date).
create unique index if not exists episodes_todays_pick_uidx on public.episodes (todays_pick_date)
  where todays_pick_date is not null;
create index if not exists shorts_feed_idx       on public.shorts (status, publish_at desc);

-- ================================================================ updated_at + "catalog changed" signal
-- Counter-only updates (views/likes) do NOT count as content changes, so they
-- neither bump updated_at nor fire the catalog notification.
create or replace function public.content_changed(o jsonb, n jsonb) returns boolean
language sql immutable as $$
  select (o - 'views' - 'likes' - 'updated_at') is distinct from (n - 'views' - 'likes' - 'updated_at')
$$;

create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' and not public.content_changed(to_jsonb(old), to_jsonb(new)) then
    new.updated_at = old.updated_at;
  else
    new.updated_at = now();
  end if;
  return new;
end $$;

create or replace function public.notify_catalog_change() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' and not public.content_changed(to_jsonb(old), to_jsonb(new)) then
    return null;
  end if;
  perform pg_notify('kahani_catalog', tg_table_name);
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['genres', 'series', 'episodes', 'shorts'] loop
    execute format('drop trigger if exists %I on public.%I', t || '_touch', t);
    execute format('create trigger %I before update on public.%I for each row execute function public.touch_updated_at()', t || '_touch', t);
    execute format('drop trigger if exists %I on public.%I', t || '_catalog_notify', t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.notify_catalog_change()', t || '_catalog_notify', t);
  end loop;
end $$;

-- ================================================================ users
create table if not exists public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  phone         text,
  display_name  text not null default '',
  language      text not null default 'hi',
  interests     text[] not null default '{}',
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index if not exists profiles_phone_idx on public.profiles (phone);

-- New auth user (incl. anonymous) -> profile row. Phone is copied when OTP links it.
create or replace function public.handle_auth_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, phone) values (new.id, nullif(new.phone, ''))
  on conflict (id) do update set phone = coalesce(excluded.phone, public.profiles.phone), updated_at = now();
  return new;
end $$;
revoke execute on function public.handle_auth_user() from public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_auth_user();
drop trigger if exists on_auth_user_phone on auth.users;
create trigger on_auth_user_phone after update of phone on auth.users
  for each row when (new.phone is distinct from old.phone) execute function public.handle_auth_user();

-- Users who signed up before v4 get a profile too.
insert into public.profiles (id, phone)
select id, nullif(phone::text, '') from auth.users
on conflict (id) do nothing;

-- ---------------------------------------------------------------- admins
create table if not exists public.admins (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  role        text not null default 'editor' check (role in ('owner', 'editor')),
  created_at  timestamptz not null default now()
);

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid())
$$;

create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid() and role = 'owner')
$$;

-- ---------------------------------------------------------------- entitlements (Premium)
-- Written by the revenuecat-webhook Edge Function (service role) and by admins
-- (complimentary Premium, source = 'admin', via admin_set_premium()).
create table if not exists public.entitlements (
  user_id        uuid primary key references auth.users(id) on delete cascade,
  premium_until  timestamptz,
  source         text not null default 'revenuecat',   -- 'revenuecat' | 'admin'
  product_id     text,
  store          text,
  last_event_at  timestamptz,                          -- ignore out-of-order webhook events
  updated_at     timestamptz not null default now()
);
-- The paid store expiry, written by revenuecat-webhook on every event, also while a
-- longer admin gift keeps source = 'admin'. Gift changes never end Premium before it.
alter table public.entitlements add column if not exists store_until timestamptz;
update public.entitlements set store_until = premium_until
  where source = 'revenuecat' and store_until is null and premium_until is not null;

create or replace function public.is_premium(p_user uuid default auth.uid()) returns boolean
language sql stable security definer set search_path = public as $$
  -- Only your own status (admins: anyone's).
  select coalesce((select premium_until > now() from public.entitlements
                    where user_id = p_user and (p_user = auth.uid() or public.is_admin())), false)
$$;

-- ---------------------------------------------------------------- ad unlocks
-- One row = this user unlocked this 'ad' episode by finishing a rewarded ad.
-- One ad inserts a batch: the episode plus the next 'ad' episodes of its series
-- (AD_UNLOCK_EPISODES, default 3; found with episodes_series_idx).
-- Inserted only by Edge Functions (admob-ssv, or video-token's rate-limited client claim).
create table if not exists public.ad_unlocks (
  user_id     uuid not null references auth.users(id) on delete cascade,
  episode_id  text not null references public.episodes(id) on delete cascade,
  source      text not null default 'ssv',           -- 'ssv' | 'client'
  created_at  timestamptz not null default now(),
  primary key (user_id, episode_id)
);

-- AdMob SSV replay protection (transaction ids already seen).
-- Kept 30 days (retention_cleanup(), daily cron) and deleted with the account
-- (on_auth_user_deleted trigger). No foreign key: see on_auth_user_deleted.
-- admob-ssv ignores callbacks older than ADMOB_SSV_MAX_AGE_SEC (at most 7 days),
-- so 30 days of transaction ids still block every replay it would accept.
create table if not exists public.admob_ssv_log (
  transaction_id  text primary key,
  user_id         uuid,
  episode_id      text,
  ad_unit         text,
  created_at      timestamptz not null default now()
);
create index if not exists admob_ssv_log_created_idx on public.admob_ssv_log (created_at);
create index if not exists admob_ssv_log_user_idx on public.admob_ssv_log (user_id);

-- ---------------------------------------------------------------- rate limits
-- Fixed-window counters used by RPCs and Edge Functions:
--   'video_token' / 'video_token_short' (per hour), 'ad_claim' (per day = the ad-unlock rate table),
--   'views', 'view:<kind>:<id>', 'likes'.
create table if not exists public.rate_limits (
  user_id       uuid not null,
  bucket        text not null,
  window_start  timestamptz not null,
  hits          int  not null default 0,
  primary key (user_id, bucket, window_start)
);
create index if not exists rate_limits_window_idx on public.rate_limits (window_start);

-- Returns true while the caller is within p_max hits for the current window.
create or replace function public.hit_rate_limit(p_user uuid, p_bucket text, p_window_seconds int, p_max int)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_start timestamptz := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  v_hits  int;
begin
  insert into public.rate_limits (user_id, bucket, window_start, hits)
  values (p_user, p_bucket, v_start, 1)
  on conflict (user_id, bucket, window_start) do update set hits = public.rate_limits.hits + 1
  returning hits into v_hits;
  if random() < 0.001 then
    delete from public.rate_limits where window_start < now() - interval '2 days';
  end if;
  return v_hits <= p_max;
end $$;

-- Same, counting p_hits at once (video-token's Shorts batch: one call, up to 10 tokens,
-- counts as 10 against SHORT_TOKEN_PER_HOUR).
create or replace function public.hit_rate_limit_n(p_user uuid, p_bucket text, p_window_seconds int, p_max int,
                                                   p_hits int)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_start timestamptz := to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  v_hits  int;
begin
  if p_hits is null or p_hits not between 1 and 100 then
    raise exception 'hits must be 1-100' using errcode = '22023';
  end if;
  insert into public.rate_limits (user_id, bucket, window_start, hits)
  values (p_user, p_bucket, v_start, p_hits)
  on conflict (user_id, bucket, window_start) do update set hits = public.rate_limits.hits + excluded.hits
  returning hits into v_hits;
  return v_hits <= p_max;
end $$;

-- ---------------------------------------------------------------- user library sync
create table if not exists public.user_list (
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  series_id   text not null,
  created_at  timestamptz not null default now(),
  primary key (user_id, series_id)
);

create table if not exists public.user_progress (
  user_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  episode_id    text not null,
  position_sec  int  not null default 0 check (position_sec >= 0),
  completed     boolean not null default false,
  updated_at    timestamptz not null default now(),
  primary key (user_id, episode_id)
);

-- Likes are changed only through toggle_like() so counters stay correct.
-- episode_id holds the episode id (kind 'episode') or the short id (kind 'short').
create table if not exists public.user_likes (
  user_id     uuid not null references auth.users(id) on delete cascade,
  episode_id  text not null,
  kind        text not null default 'episode' check (kind in ('episode', 'short')),
  created_at  timestamptz not null default now(),
  primary key (user_id, kind, episode_id)
);

-- ---------------------------------------------------------------- counters (RPC)
-- select bump_view('mahabharat-untold-09')  -> new view count (1 per user per item per 6 h).
create or replace function public.bump_view(p_episode_id text, p_kind text default 'episode')
returns bigint language plpgsql security definer set search_path = public as $$
declare
  v_uid    uuid := auth.uid();
  v_views  bigint;
  v_series text;
begin
  if v_uid is null then raise exception 'sign in required' using errcode = '42501'; end if;
  if p_kind not in ('episode', 'short') then raise exception 'bad kind' using errcode = '22023'; end if;
  if p_kind = 'episode' then
    select views, series_id into v_views, v_series from public.episodes
     where id = p_episode_id and status = 'published';
  else
    select views, series_id into v_views, v_series from public.shorts
     where id = p_episode_id and status = 'published';
  end if;
  if not found then raise exception 'not found' using errcode = 'P0002'; end if;

  if not public.hit_rate_limit(v_uid, 'views', 3600, 600)
     or not public.hit_rate_limit(v_uid, 'view:' || p_kind || ':' || p_episode_id, 21600, 1) then
    return v_views;                                   -- counted already / too many: no-op
  end if;

  if p_kind = 'episode' then
    update public.episodes set views = views + 1 where id = p_episode_id returning views into v_views;
    update public.series   set views = views + 1 where id = v_series;
  else
    update public.shorts   set views = views + 1 where id = p_episode_id returning views into v_views;
  end if;
  return v_views;
end $$;

-- select toggle_like('mahabharat-untold-09')  -> {"liked": true, "likes": 12001}
create or replace function public.toggle_like(p_episode_id text, p_kind text default 'episode')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_uid   uuid := auth.uid();
  v_liked boolean;
  v_likes bigint;
begin
  if v_uid is null then raise exception 'sign in required' using errcode = '42501'; end if;
  if p_kind not in ('episode', 'short') then raise exception 'bad kind' using errcode = '22023'; end if;
  if p_kind = 'episode' then
    perform 1 from public.episodes where id = p_episode_id and status = 'published';
  else
    perform 1 from public.shorts where id = p_episode_id and status = 'published';
  end if;
  if not found then raise exception 'not found' using errcode = 'P0002'; end if;
  if not public.hit_rate_limit(v_uid, 'likes', 3600, 120) then
    raise exception 'too many likes, try later' using errcode = '54000';
  end if;

  delete from public.user_likes where user_id = v_uid and kind = p_kind and episode_id = p_episode_id;
  if found then
    v_liked := false;
  else
    insert into public.user_likes (user_id, episode_id, kind) values (v_uid, p_episode_id, p_kind);
    v_liked := true;
  end if;

  if p_kind = 'episode' then
    update public.episodes set likes = greatest(likes + case when v_liked then 1 else -1 end, 0)
     where id = p_episode_id returning likes into v_likes;
  else
    update public.shorts set likes = greatest(likes + case when v_liked then 1 else -1 end, 0)
     where id = p_episode_id returning likes into v_likes;
  end if;
  return jsonb_build_object('liked', v_liked, 'likes', v_likes);
end $$;

-- ---------------------------------------------------------------- media jobs (admin uploads -> packaging)
-- status: 'uploading' (presigned URL handed out) -> 'queued' (upload finished; the
-- admin panel sets this) -> 'processing' (packager claimed it) -> 'done' | 'failed'.
create table if not exists public.media_jobs (
  id            uuid primary key default gen_random_uuid(),
  kind          text not null check (kind in ('episode', 'short')),
  target_id     text not null,                       -- episodes.id / shorts.id
  incoming_key  text not null,                       -- 'incoming/<uuid>.mp4'
  status        text not null default 'queued'
                check (status in ('uploading', 'queued', 'processing', 'done', 'failed', 'cancelled')),
  error         text,
  progress      int  not null default 0 check (progress between 0 and 100),
  media_path    text,                                -- result: 'v/<id>/<ver>/master.m3u8'
  media_ver     text,
  result        jsonb not null default '{}',         -- duration_sec, poster_url, clip_url, ...
  attempts      int  not null default 0,
  worker        text,
  created_by    uuid default auth.uid(),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  started_at    timestamptz,
  finished_at   timestamptz
);
create index if not exists media_jobs_status_idx on public.media_jobs (status, created_at);
create index if not exists media_jobs_target_idx on public.media_jobs (kind, target_id);

drop trigger if exists media_jobs_touch on public.media_jobs;
create trigger media_jobs_touch before update on public.media_jobs
  for each row execute function public.touch_updated_at();

-- Packager (service role): atomically take the oldest queued job.
create or replace function public.claim_media_job(p_worker text default 'packager')
returns setof public.media_jobs language sql security definer set search_path = public as $$
  update public.media_jobs j
     set status = 'processing', started_at = now(), attempts = j.attempts + 1, worker = p_worker, error = null
   where j.id = (select id from public.media_jobs where status = 'queued'
                  order by created_at for update skip locked limit 1)
  returning j.*
$$;

-- ---------------------------------------------------------------- catalog publish log
create table if not exists public.catalog_publish_log (
  id            bigserial primary key,
  created_at    timestamptz not null default now(),
  published_by  uuid,                                -- admin user id; null = service key (Hermes/cron)
  trigger       text not null default 'admin',       -- 'admin' | 'hermes' | 'packager' | 'cron'
  ok            boolean not null default true,
  version       text,
  bytes         int,
  counts        jsonb not null default '{}',
  error         text
);
create index if not exists catalog_publish_log_created_idx on public.catalog_publish_log (created_at desc);
-- The moment publish-catalog read the content ("released up to" time of that catalog).
-- Null on rows from before this column / an older function: catalog_publish_due()
-- then uses created_at minus a minute.
alter table public.catalog_publish_log add column if not exists built_at timestamptz;

-- "Is the public catalog stale?" for the admin dashboard.
create or replace view public.catalog_status with (security_invoker = true) as
select
  (select max(created_at) from public.catalog_publish_log where ok) as last_published_at,
  greatest((select max(updated_at) from public.genres),
           (select max(updated_at) from public.series),
           (select max(updated_at) from public.episodes),
           (select max(updated_at) from public.shorts)) as content_changed_at;

-- "Should the every-minute cron call publish-catalog now?" (end of this file; the
-- cron runs this in SQL, so idle minutes cost no Edge Function call). True when:
--   * no successful publish yet, or the last one is older than p_refresh (keeps
--     views/likes fresh, like CATALOG_COUNTS_REFRESH_MIN, and is a safety net);
--   * a published episode or short with a video, in a visible series, has gone
--     live since the last catalog was built (publish_at in (built_at, now()]);
--   * content was edited since then and at least p_grace ago (Hermes approvals and
--     edits, SQL fixes, an admin tab closed before its 15 s auto-publish; the grace
--     lets the admin panel's own publish land first, so a save costs one call).
-- Service role / cron (postgres) only.
create or replace function public.catalog_publish_due(p_refresh interval default interval '6 hours',
                                                      p_grace interval default interval '1 minute')
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  v_now   timestamptz := now();
  v_grace interval := coalesce(p_grace, interval '1 minute');
  v_last  timestamptz;
begin
  select max(coalesce(l.built_at, l.created_at - interval '1 minute')) into v_last
    from public.catalog_publish_log l where l.ok;
  if v_last is null or v_last <= v_now - coalesce(p_refresh, interval '6 hours') then
    return true;
  end if;

  if exists (select 1 from public.episodes e join public.series s on s.id = e.series_id
              where e.status = 'published' and e.publish_at > v_last and e.publish_at <= v_now
                and s.hidden is not true
                and (coalesce(e.media_path, '') <> '' or coalesce(e.video_url, '') <> ''))
     or exists (select 1 from public.shorts h join public.series s on s.id = h.series_id
              where h.status = 'published' and h.publish_at > v_last and h.publish_at <= v_now
                and s.hidden is not true
                and (coalesce(h.media_path, '') <> '' or coalesce(h.video_url, '') <> '')) then
    return true;
  end if;

  return exists (select 1 from public.genres   where updated_at > v_last and updated_at <= v_now - v_grace)
      or exists (select 1 from public.series   where updated_at > v_last and updated_at <= v_now - v_grace)
      or exists (select 1 from public.episodes where updated_at > v_last and updated_at <= v_now - v_grace)
      or exists (select 1 from public.shorts   where updated_at > v_last and updated_at <= v_now - v_grace);
end $$;
revoke execute on function public.catalog_publish_due(interval, interval) from public, anon, authenticated;
grant execute on function public.catalog_publish_due(interval, interval) to service_role;

-- ================================================================ admin RPCs
-- Owner: add an existing user (by e-mail) as admin. They must have signed in once
-- (or been invited from Supabase > Authentication > Users > Invite).
create or replace function public.admin_add(p_email text, p_role text default 'editor')
returns uuid language plpgsql security definer set search_path = public, auth as $$
declare v_id uuid;
begin
  if not public.is_owner() then raise exception 'owners only' using errcode = '42501'; end if;
  if p_role not in ('owner', 'editor') then raise exception 'bad role' using errcode = '22023'; end if;
  select id into v_id from auth.users where lower(email) = lower(trim(p_email)) limit 1;
  if v_id is null then raise exception 'no user with that e-mail; invite them first' using errcode = 'P0002'; end if;
  insert into public.admins (user_id, role) values (v_id, p_role)
  on conflict (user_id) do update set role = excluded.role;
  return v_id;
end $$;

-- Admin: find users by phone (any part), e-mail or user id.
create or replace function public.admin_find_users(p_query text)
returns table (user_id uuid, phone text, email text, display_name text, created_at timestamptz,
               is_anonymous boolean, premium_until timestamptz, premium_source text)
language plpgsql stable security definer set search_path = public, auth as $$
declare q text := trim(coalesce(p_query, ''));
begin
  if not public.is_admin() then raise exception 'admins only' using errcode = '42501'; end if;
  if length(q) < 3 then return; end if;
  return query
    -- The verified auth phone wins; profiles.phone is only a copy (users cannot write it).
    select u.id, coalesce(nullif(u.phone::text, ''), p.phone), u.email::text, coalesce(p.display_name, ''), u.created_at,
           coalesce(u.is_anonymous, false), e.premium_until, e.source
      from auth.users u
      left join public.profiles p on p.id = u.id
      left join public.entitlements e on e.user_id = u.id
     where u.id::text = q
        or regexp_replace(coalesce(nullif(u.phone::text, ''), p.phone, ''), '\D', '', 'g')
           like '%' || regexp_replace(q, '\D', '', 'g') || '%' and regexp_replace(q, '\D', '', 'g') <> ''
        or lower(coalesce(u.email::text, '')) like '%' || lower(q) || '%'
     order by u.created_at desc
     limit 50;
end $$;

-- Admin: grant complimentary Premium until a time, or revoke (p_until = null).
-- A live store subscription (store_until) is never cut short: a shorter gift or a
-- revoke falls back to the paid expiry and hands the row back to the webhook.
create or replace function public.admin_set_premium(p_user uuid, p_until timestamptz)
returns public.entitlements language plpgsql security definer set search_path = public as $$
declare
  v_row public.entitlements;
  v_until timestamptz := coalesce(p_until, now());
begin
  if not public.is_admin() then raise exception 'admins only' using errcode = '42501'; end if;
  insert into public.entitlements as e (user_id, premium_until, source, updated_at)
  values (p_user, v_until, 'admin', now())
  on conflict (user_id) do update
    set premium_until = greatest(v_until, e.store_until),
        source = case when e.store_until > now() and e.store_until >= v_until then 'revenuecat' else 'admin' end,
        updated_at = now()
  returning * into v_row;
  return v_row;
end $$;

-- ================================================================ privileges
-- Functions are executable by PUBLIC by default: lock the internal ones down.
revoke execute on function public.hit_rate_limit(uuid, text, int, int) from public, anon, authenticated;
revoke execute on function public.hit_rate_limit_n(uuid, text, int, int, int) from public, anon, authenticated;
revoke execute on function public.claim_media_job(text) from public, anon, authenticated;
revoke execute on function public.bump_view(text, text) from public, anon;
revoke execute on function public.toggle_like(text, text) from public, anon;
revoke execute on function public.admin_add(text, text) from public, anon;
revoke execute on function public.admin_find_users(text) from public, anon;
revoke execute on function public.admin_set_premium(uuid, timestamptz) from public, anon;
grant execute on function public.hit_rate_limit(uuid, text, int, int) to service_role;
grant execute on function public.hit_rate_limit_n(uuid, text, int, int, int) to service_role;
grant execute on function public.claim_media_job(text) to service_role;
grant execute on function public.bump_view(text, text), public.toggle_like(text, text),
  public.admin_add(text, text), public.admin_find_users(text),
  public.admin_set_premium(uuid, timestamptz) to authenticated, service_role;
grant execute on function public.is_admin(), public.is_owner(), public.is_premium(uuid)
  to anon, authenticated, service_role;

grant usage on schema public to anon, authenticated, service_role;
grant select on public.genres, public.series, public.episodes, public.shorts, public.catalog_status
  to anon, authenticated;
grant insert, update, delete on public.genres, public.series, public.episodes, public.shorts
  to authenticated;                                   -- RLS: admins only
-- Profiles: users edit their name/language/interests only. phone is copied from the
-- verified auth phone by handle_auth_user() — never user-writable (admin lookup by phone).
revoke insert, update on public.profiles from authenticated;
grant select on public.profiles to authenticated;
grant insert (id, display_name, language, interests), update (display_name, language, interests)
  on public.profiles to authenticated;
grant select, insert, update, delete on public.user_list, public.user_progress to authenticated;
grant select on public.user_likes, public.ad_unlocks to authenticated;
grant select, insert, update, delete on public.entitlements, public.admins, public.media_jobs to authenticated;
grant select on public.catalog_publish_log to authenticated;
revoke all on public.profiles, public.admins, public.entitlements, public.ad_unlocks, public.admob_ssv_log,
  public.rate_limits, public.user_list, public.user_progress, public.user_likes, public.media_jobs,
  public.catalog_publish_log from anon;
revoke all on public.admob_ssv_log, public.rate_limits from authenticated;
grant all on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;

-- ================================================================ row level security
alter table public.genres              enable row level security;
alter table public.series              enable row level security;
alter table public.episodes            enable row level security;
alter table public.shorts              enable row level security;
alter table public.profiles            enable row level security;
alter table public.admins              enable row level security;
alter table public.entitlements        enable row level security;
alter table public.ad_unlocks          enable row level security;
alter table public.admob_ssv_log       enable row level security;   -- no policies: service role only
alter table public.rate_limits         enable row level security;   -- no policies: service role only
alter table public.user_list           enable row level security;
alter table public.user_progress       enable row level security;
alter table public.user_likes          enable row level security;
alter table public.media_jobs          enable row level security;
alter table public.catalog_publish_log enable row level security;

-- ---- content: public read
drop policy if exists "public read genres" on public.genres;
create policy "public read genres" on public.genres for select using (true);

drop policy if exists "public read series" on public.series;
create policy "public read series" on public.series for select using (not hidden);

-- Published episodes that are out now (scheduled ones stay hidden from everyone, Premium
-- included), never from a hidden series. Legacy rows keep a PUBLIC mp4 link in video_url,
-- which would bypass video-token's premium / ad checks: those rows are listed publicly only
-- when they are free (the CDN catalog never contains video_url; playback goes through
-- video-token). Re-package legacy premium/ad videos to HLS (media_path).
-- Episodes of an exclusive (Premium-only) series never count as free here.
drop policy if exists "public read published episodes" on public.episodes;
create policy "public read published episodes" on public.episodes
  for select using (
    status = 'published' and publish_at <= now()
    and exists (select 1 from public.series s where s.id = series_id and not s.hidden)
    and (video_url = '' or (access = 'free'
      and not exists (select 1 from public.series x where x.id = series_id and x.exclusive)))
  );

drop policy if exists "public read published shorts" on public.shorts;
create policy "public read published shorts" on public.shorts
  for select using (
    status = 'published' and publish_at <= now()
    and exists (select 1 from public.series s where s.id = series_id and not s.hidden)
  );

-- ---- content: admins read everything (incl. pending/hidden) and write
do $$
declare t text;
begin
  foreach t in array array['genres', 'series', 'episodes', 'shorts'] loop
    execute format('drop policy if exists "admin read all %1$s" on public.%1$I', t);
    execute format('create policy "admin read all %1$s" on public.%1$I for select to authenticated using ((select public.is_admin()))', t);
    execute format('drop policy if exists "admin insert %1$s" on public.%1$I', t);
    execute format('create policy "admin insert %1$s" on public.%1$I for insert to authenticated with check ((select public.is_admin()))', t);
    execute format('drop policy if exists "admin update %1$s" on public.%1$I', t);
    execute format('create policy "admin update %1$s" on public.%1$I for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()))', t);
    execute format('drop policy if exists "admin delete %1$s" on public.%1$I', t);
    execute format('create policy "admin delete %1$s" on public.%1$I for delete to authenticated using ((select public.is_admin()))', t);
  end loop;
end $$;

-- ---- profiles
drop policy if exists "own profile read" on public.profiles;
create policy "own profile read" on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select public.is_admin()));
drop policy if exists "own profile insert" on public.profiles;
create policy "own profile insert" on public.profiles for insert to authenticated
  with check (id = (select auth.uid()));
drop policy if exists "own profile update" on public.profiles;
create policy "own profile update" on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- ---- admins (anyone signed in can see whether THEY are an admin; owners manage)
drop policy if exists "admins read" on public.admins;
create policy "admins read" on public.admins for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_admin()));
drop policy if exists "owners insert admins" on public.admins;
create policy "owners insert admins" on public.admins for insert to authenticated
  with check ((select public.is_owner()));
drop policy if exists "owners update admins" on public.admins;
create policy "owners update admins" on public.admins for update to authenticated
  using ((select public.is_owner())) with check ((select public.is_owner()));
drop policy if exists "owners delete admins" on public.admins;
create policy "owners delete admins" on public.admins for delete to authenticated
  using ((select public.is_owner()) and user_id <> (select auth.uid()));   -- can't remove yourself

-- ---- entitlements
drop policy if exists "own entitlement read" on public.entitlements;
create policy "own entitlement read" on public.entitlements for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_admin()));
drop policy if exists "admin write entitlements" on public.entitlements;
create policy "admin write entitlements" on public.entitlements for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()) and source = 'admin');

-- ---- ad unlocks (read own; written by Edge Functions)
drop policy if exists "own ad unlocks read" on public.ad_unlocks;
create policy "own ad unlocks read" on public.ad_unlocks for select to authenticated
  using (user_id = (select auth.uid()) or (select public.is_admin()));

-- ---- library sync: own rows
drop policy if exists "own list" on public.user_list;
create policy "own list" on public.user_list for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists "own progress" on public.user_progress;
create policy "own progress" on public.user_progress for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists "own likes read" on public.user_likes;
create policy "own likes read" on public.user_likes for select to authenticated
  using (user_id = (select auth.uid()));

-- ---- user-writable rows: bounded (any anonymous account can write these through
-- the REST API, so cap their size and count). Ids use the same format video-token
-- accepts; NOT VALID = existing rows are not re-checked, new writes are.
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'user_progress_episode_id_fmt') then
    alter table public.user_progress add constraint user_progress_episode_id_fmt
      check (episode_id ~ '^[A-Za-z0-9_-]{1,120}$') not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'user_list_series_id_fmt') then
    alter table public.user_list add constraint user_list_series_id_fmt
      check (series_id ~ '^[A-Za-z0-9_-]{1,120}$') not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'profiles_display_name_len') then
    alter table public.profiles add constraint profiles_display_name_len
      check (char_length(display_name) <= 100) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'profiles_language_len') then
    alter table public.profiles add constraint profiles_language_len
      check (char_length(language) <= 10) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'profiles_interests_cap') then
    alter table public.profiles add constraint profiles_interests_cap
      check (cardinality(interests) <= 30 and char_length(array_to_string(interests, ',')) <= 600) not valid;
  end if;
end $$;

-- At most N rows per user (trigger argument 1) in user_progress / user_list. An
-- upsert of a row the user already has (argument 2 = its key column) always passes,
-- so the app's progress sync keeps working at the cap.
create or replace function public.cap_user_rows() returns trigger
language plpgsql security definer set search_path = '' as $$
declare n int; v_key text; v_exists boolean;
begin
  v_key := to_jsonb(new) ->> tg_argv[1];
  execute format('select exists (select 1 from public.%I where user_id = $1 and %I = $2)', tg_table_name, tg_argv[1])
    into v_exists using new.user_id, v_key;
  if v_exists then return new; end if;
  execute format('select count(*) from public.%I where user_id = $1', tg_table_name) into n using new.user_id;
  if n >= tg_argv[0]::int then
    raise exception 'row limit reached' using errcode = '54000';
  end if;
  return new;
end $$;
revoke execute on function public.cap_user_rows() from public, anon, authenticated;
drop trigger if exists user_progress_cap on public.user_progress;
create trigger user_progress_cap before insert on public.user_progress
  for each row execute function public.cap_user_rows('5000', 'episode_id');
drop trigger if exists user_list_cap on public.user_list;
create trigger user_list_cap before insert on public.user_list
  for each row execute function public.cap_user_rows('1000', 'series_id');

-- ---- media jobs + publish log: admins
drop policy if exists "admin media jobs" on public.media_jobs;
create policy "admin media jobs" on public.media_jobs for all to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));
drop policy if exists "admin read publish log" on public.catalog_publish_log;
create policy "admin read publish log" on public.catalog_publish_log for select to authenticated
  using ((select public.is_admin()));

-- ================================================================ analytics (daily counts, no raw events)
-- Written only by the `track` Edge Function (the app's batched events) and by
-- revenuecat-webhook, through analytics_ingest() (service role). Read by admins
-- through admin_analytics() (admin panel > Analytics). Days are IST dates.
-- Size stays small on the free tier: one row per (day, metric, dim) and one row
-- per user (first/last active day, install source, funnel steps). Raw events
-- are never stored; per-episode rows are pruned after 120 days, the rest after 400.
create table if not exists public.analytics_daily (
  day     date   not null,
  metric  text   not null,                    -- 'dau', 'new_users', 'ad_unlock', 'episode_start', ...
  dim     text   not null default '',         -- e.g. share target, install source, '<seriesId>#<part>'
  count   bigint not null default 0,
  primary key (day, metric, dim)
);

-- One row per viewer (anonymous ids included). Deleted with the account.
create table if not exists public.analytics_users (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  first_day   date not null,                  -- first day seen (IST)
  last_day    date not null,                  -- last day counted as active
  source      text,                           -- install source, once
  funnel      smallint not null default 0,    -- bits: 1 insta, 2 part2, 4 ad, 8 premium
  last_batch  text not null default ''        -- the app's last batch id (a retried batch counts once)
);

-- Adds n to one daily counter.
create or replace function public.analytics_bump(p_day date, p_metric text, p_dim text, p_n bigint default 1)
returns void language sql security definer set search_path = public as $$
  insert into public.analytics_daily (day, metric, dim, count) values (p_day, p_metric, coalesce(p_dim, ''), p_n)
  on conflict (day, metric, dim) do update set count = public.analytics_daily.count + excluded.count;
$$;

-- p_counts: [{"day":"2026-12-12","metric":"share","dim":"whatsappStatus","n":2}, ...] (summed already)
-- p_days:   IST days the user was active in this batch, oldest first -> 'dau', 'ret_d1', 'ret_d7'
-- p_source: install source (counted once per user, on their first day)
-- p_steps:  [{"day":"…","step":"insta"|"part2"|"ad"|"premium"}] in order. A step counts once per
--           user and only after the one before it (premium only needs part2).
-- p_user null = server-side counts only (revenuecat-webhook).
-- Returns 'ok', 'duplicate' (same batch id as last time) or 'limited' (600 batches a day).
create or replace function public.analytics_ingest(
  p_user uuid, p_batch text, p_counts jsonb,
  p_days date[] default '{}', p_source text default null, p_steps jsonb default '[]')
returns text language plpgsql security definer set search_path = public as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_steps constant text[] := array['insta', 'part2', 'ad', 'premium'];
  u     public.analytics_users;
  d     date;
  st    jsonb;
  v_i   int;
  v_bit int;
  v_need int;
begin
  if p_user is not null then
    if not public.hit_rate_limit(p_user, 'track', 86400, 600) then return 'limited'; end if;
    d := coalesce(p_days[1], v_today);
    insert into public.analytics_users (user_id, first_day, last_day) values (p_user, d, d - 1)
    on conflict (user_id) do nothing;
    if found then perform public.analytics_bump(d, 'new_users', ''); end if;
    select * into u from public.analytics_users where user_id = p_user for update;
    if coalesce(p_batch, '') <> '' and u.last_batch = p_batch then return 'duplicate'; end if;

    foreach d in array coalesce(p_days, '{}'::date[]) loop
      if d > u.last_day and d <= v_today + 1 then
        perform public.analytics_bump(d, 'dau', '');
        if d = u.first_day + 1 then perform public.analytics_bump(u.first_day, 'ret_d1', ''); end if;
        if d = u.first_day + 7 then perform public.analytics_bump(u.first_day, 'ret_d7', ''); end if;
        u.last_day := d;
      end if;
    end loop;

    if p_source is not null and u.source is null then
      u.source := left(p_source, 20);
      perform public.analytics_bump(u.first_day, 'install_source', u.source);
    end if;

    for st in select * from jsonb_array_elements(coalesce(p_steps, '[]'::jsonb)) loop
      v_i := array_position(v_steps, st->>'step');
      continue when v_i is null;
      v_bit := 1 << (v_i - 1);
      v_need := case v_i when 1 then 0 when 4 then 2 else 1 << (v_i - 2) end;
      if u.funnel & v_bit = 0 and (v_need = 0 or u.funnel & v_need <> 0) then
        u.funnel := u.funnel | v_bit;
        perform public.analytics_bump((st->>'day')::date, 'funnel', st->>'step');
      end if;
    end loop;

    update public.analytics_users
       set last_day = u.last_day, source = u.source, funnel = u.funnel, last_batch = coalesce(p_batch, '')
     where user_id = p_user;
  end if;

  insert into public.analytics_daily (day, metric, dim, count)
  select (c->>'day')::date, left(c->>'metric', 40), left(coalesce(c->>'dim', ''), 100), sum((c->>'n')::bigint)
    from jsonb_array_elements(coalesce(p_counts, '[]'::jsonb)) c
   where (c->>'day')::date between v_today - 8 and v_today + 1 and (c->>'n')::bigint > 0
     -- Per-part counts only for real episodes: made-up ids must not add rows.
     and (c->>'metric' not in ('episode_start', 'episode_complete')
          or exists (select 1 from public.episodes e
                      where e.series_id = split_part(c->>'dim', '#', 1)
                        and e.episode_number::text = split_part(c->>'dim', '#', 2)
                        and e.status = 'published'))
   group by 1, 2, 3
  on conflict (day, metric, dim) do update set count = public.analytics_daily.count + excluded.count;

  -- Housekeeping now and then (no pg_cron needed).
  if random() < 0.002 then
    delete from public.analytics_daily
     where day < v_today - 400
        or (day < v_today - 120 and metric in ('episode_start', 'episode_complete', 'part2_start'));
  end if;
  return 'ok';
end $$;

-- Admin panel > Analytics: everything for the last p_days IST days (1-120) in one call.
-- days:      [{day, dau, new_users, app_open, ad_unlock, ..., "premium_purchase:app": n}]
-- sources / funnel / shares: {dim: total}
-- retention: [{day, new_users, d1, d7}] per first day
-- series:    [{id, title, parts: [{ep, starts, completes}]}] (top 12 by starts)
create or replace function public.admin_analytics(p_days int default 30)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_from  date;
  v_out   jsonb;
begin
  if current_setting('role', true) is distinct from 'service_role' and not public.is_admin() then raise exception 'admins only' using errcode = '42501'; end if;
  v_from := v_today - (least(greatest(coalesce(p_days, 30), 1), 120) - 1);
  with d as (
    select day, metric, dim, count from public.analytics_daily where day between v_from and v_today
  ), per_day as (
    select day, jsonb_object_agg(k, n) as vals from (
      select day, case when metric = 'premium_purchase' then metric || ':' || dim else metric end as k,
             sum(count) as n
        from d where metric not in ('funnel', 'install_source', 'ret_d1', 'ret_d7')
       group by 1, 2
    ) x group by day
  ), eps as (
    select split_part(dim, '#', 1) as sid, split_part(dim, '#', 2)::int as ep,
           sum(count) filter (where metric = 'episode_start') as starts,
           sum(count) filter (where metric = 'episode_complete') as completes
      from d where metric in ('episode_start', 'episode_complete') and dim ~ '^[^#]+#[0-9]{1,4}$'
     group by 1, 2
  ), top as (
    select sid, sum(starts) as total from eps group by sid order by total desc nulls last limit 12
  )
  select jsonb_build_object(
    'from', v_from,
    'today', v_today,
    'days', (select coalesce(jsonb_agg(jsonb_build_object('day', g.day) || coalesce(p.vals, '{}'::jsonb) order by g.day), '[]'::jsonb)
               from (select generate_series(v_from, v_today, interval '1 day')::date as day) g
               left join per_day p on p.day = g.day),
    'sources', (select coalesce(jsonb_object_agg(dim, n), '{}'::jsonb)
                  from (select dim, sum(count) n from d where metric = 'install_source' group by dim) x),
    'funnel', (select coalesce(jsonb_object_agg(dim, n), '{}'::jsonb)
                 from (select dim, sum(count) n from d where metric = 'funnel' group by dim) x),
    'shares', (select coalesce(jsonb_object_agg(dim, n), '{}'::jsonb)
                 from (select dim, sum(count) n from d where metric = 'share' group by dim) x),
    'retention', (select coalesce(jsonb_agg(jsonb_build_object('day', day, 'new_users', nu, 'd1', d1, 'd7', d7)
                                            order by day), '[]'::jsonb)
                    from (select day,
                                 coalesce(sum(count) filter (where metric = 'new_users'), 0) as nu,
                                 coalesce(sum(count) filter (where metric = 'ret_d1'), 0) as d1,
                                 coalesce(sum(count) filter (where metric = 'ret_d7'), 0) as d7
                            from d where metric in ('new_users', 'ret_d1', 'ret_d7') group by day) r
                   where nu > 0),
    'series', (select coalesce(jsonb_agg(jsonb_build_object(
                   'id', t.sid,
                   'title', coalesce(nullif(s.title_en, ''), s.title, t.sid),
                   'parts', (select jsonb_agg(jsonb_build_object('ep', e.ep, 'starts', coalesce(e.starts, 0),
                                                                 'completes', coalesce(e.completes, 0)) order by e.ep)
                               from eps e where e.sid = t.sid)) order by t.total desc nulls last), '[]'::jsonb)
                 from top t left join public.series s on s.id = t.sid)
  ) into v_out;
  return v_out;
end $$;

revoke execute on function public.analytics_bump(date, text, text, bigint) from public, anon, authenticated;
revoke execute on function public.analytics_ingest(uuid, text, jsonb, date[], text, jsonb) from public, anon, authenticated;
revoke execute on function public.admin_analytics(int) from public, anon;
grant execute on function public.analytics_bump(date, text, text, bigint),
  public.analytics_ingest(uuid, text, jsonb, date[], text, jsonb) to service_role;
grant execute on function public.admin_analytics(int) to authenticated, service_role;

revoke all on public.analytics_daily, public.analytics_users from anon, authenticated;
grant select on public.analytics_daily to authenticated;            -- RLS: admins only
grant all on public.analytics_daily, public.analytics_users to service_role;
alter table public.analytics_daily enable row level security;
alter table public.analytics_users enable row level security;       -- no policies: service role only

-- "Share usage data" turned off in the app: the viewer's own analytics record (first/last
-- day, install source, funnel steps) is deleted at once (privacy policy: withdrawal stops the
-- processing and deletes the data). Guests (anonymous sessions) included. Daily totals hold no
-- user id and stay. Turning it back on starts a new record. Returns true if a row was deleted.
create or replace function public.analytics_forget() returns boolean
language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'sign-in required' using errcode = '42501'; end if;
  delete from public.analytics_users where user_id = auth.uid();
  get diagnostics n = row_count;
  return n > 0;
end $$;
revoke execute on function public.analytics_forget() from public, anon;
grant execute on function public.analytics_forget() to authenticated, service_role;
drop policy if exists "admin read analytics" on public.analytics_daily;
create policy "admin read analytics" on public.analytics_daily for select to authenticated
  using ((select public.is_admin()));

-- ================================================================ legacy public storage bucket (v3)
-- Kept for old mp4 uploads. New videos live on private Cloudflare R2.
do $$ begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public) values ('media', 'media', true)
    on conflict (id) do nothing;
  end if;
end $$;

-- ================================================================ Hermes agents
-- Only a current owner can issue or revoke an agent key. Return the random
-- secret once and retain only its hash. Keys stop working if their owner
-- loses the owner role. No browser role can read even the hashed tokens.
create table if not exists public.hermes_agents (
  id           uuid primary key default gen_random_uuid(),
  name         text not null check (length(trim(name)) between 1 and 80),
  key_hash     text not null unique,
  scopes       text[] not null,
  created_by   uuid not null references public.admins(user_id) on delete cascade,
  created_at   timestamptz not null default now(),
  expires_at   timestamptz not null,
  revoked_at   timestamptz,
  last_used_at timestamptz,
  last_action  text
);
alter table public.hermes_agents enable row level security;
revoke all on public.hermes_agents from public, anon, authenticated;
grant all on public.hermes_agents to service_role;

alter table public.media_jobs add column if not exists agent_id uuid;
alter table public.media_jobs add column if not exists draft_only boolean not null default false;

create or replace function public.admin_create_agent(p_name text, p_scopes text[], p_days int default 90)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_key text := 'kh_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
begin
  if not public.is_owner() then raise exception 'owners only' using errcode = '42501'; end if;
  if p_days is null or p_days not between 1 and 365 or coalesce(length(trim(p_name)), 0) not between 1 and 80
      or coalesce(cardinality(p_scopes), 0) = 0 or not p_scopes <@ array[
        'catalog.read', 'drafts.write', 'media.upload', 'media.preview', 'catalog.edit', 'review.write',
        'catalog.publish', 'content.delete', 'analytics.read', 'users.read', 'premium.write', 'team.manage'
      ]::text[] then
    raise exception 'invalid name, permissions or expiry' using errcode = '22023';
  end if;
  insert into public.hermes_agents(name, key_hash, scopes, created_by, expires_at)
    values (trim(p_name), encode(sha256(convert_to(v_key, 'UTF8')), 'hex'),
            array(select distinct unnest(p_scopes)), auth.uid(), now() + make_interval(days => p_days))
    returning id into v_id;
  return jsonb_build_object('id', v_id, 'key', v_key);
end $$;

create or replace function public.admin_list_agents()
returns table(id uuid, name text, scopes text[], created_at timestamptz, expires_at timestamptz,
              revoked_at timestamptz, last_used_at timestamptz, last_action text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_owner() then raise exception 'owners only' using errcode = '42501'; end if;
  return query select a.id, a.name, a.scopes, a.created_at, a.expires_at, a.revoked_at, a.last_used_at, a.last_action
    from public.hermes_agents a order by a.created_at desc;
end $$;

create or replace function public.admin_revoke_agent(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_owner() then raise exception 'owners only' using errcode = '42501'; end if;
  update public.hermes_agents set revoked_at = now() where id = p_id and revoked_at is null;
end $$;

-- The Edge Function hashes the bearer before crossing the PostgREST boundary.
-- Return current permissions on every call, including tools/list.
create or replace function public.hermes_authorize(p_hash text, p_action text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a public.hermes_agents;
begin
  select h.* into a from public.hermes_agents h join public.admins u on u.user_id = h.created_by
    where h.key_hash = p_hash and h.revoked_at is null and h.expires_at > now() and u.role = 'owner';
  if not found then return null; end if;
  if not public.hit_rate_limit(a.id, 'hermes', 60, 120) then
    return jsonb_build_object('rate_limited', true);
  end if;
  update public.hermes_agents set last_used_at = now(), last_action = left(p_action, 64)
    where id = a.id and revoked_at is null;
  if not found then return null; end if;
  return jsonb_build_object('id', a.id, 'name', a.name, 'scopes', a.scopes, 'expires_at', a.expires_at);
end $$;

revoke execute on function public.admin_create_agent(text,text[],int), public.admin_list_agents(),
  public.admin_revoke_agent(uuid) from public, anon;
grant execute on function public.admin_create_agent(text,text[],int), public.admin_list_agents(),
  public.admin_revoke_agent(uuid) to authenticated;
revoke execute on function public.hermes_authorize(text,text) from public, anon, authenticated;
grant execute on function public.hermes_authorize(text,text) to service_role;

-- Both interfaces reorder in one transaction so a conflict or dropped connection
-- cannot leave partially changed numbers. Reject stale/incomplete lists.
create or replace function public.admin_reorder(p_ids text[], p_series_id text default null)
returns int language plpgsql security definer set search_path = '' as $$
declare v_ids text[];
begin
  if current_setting('role', true) is distinct from 'service_role' and not public.is_admin() then
    raise exception 'admins only' using errcode = '42501';
  end if;
  if p_series_id is null then
    lock table public.genres in share row exclusive mode;
    select array_agg(id order by id) into v_ids from public.genres;
  else
    perform 1 from public.series where id = p_series_id for update;
    perform 1 from public.episodes where series_id = p_series_id order by id for update;
    select array_agg(id order by id) into v_ids from public.episodes where series_id = p_series_id;
  end if;
  if v_ids is null or v_ids is distinct from array(select unnest(p_ids) order by 1) then
    raise exception 'list changed, refresh and retry' using errcode = '22023';
  end if;
  if p_series_id is null then
    update public.genres g set sort_order = x.pos
      from unnest(p_ids) with ordinality x(id,pos) where g.id = x.id;
  else
    update public.episodes e set episode_number = -x.pos
      from unnest(p_ids) with ordinality x(id,pos) where e.id = x.id and e.episode_number <> x.pos;
    update public.episodes set episode_number = -episode_number
      where series_id = p_series_id and episode_number < 0;
  end if;
  return cardinality(p_ids);
end $$;
revoke execute on function public.admin_reorder(text[],text) from public, anon;
grant execute on function public.admin_reorder(text[],text) to authenticated, service_role;

-- Approve an entire selection or none of it. Pending uploads are never
-- mistaken for playable episodes in the review queue.
-- Free launch: the app shows only free episodes of non-exclusive series, so publishing
-- anything else (or a short of such a series or linked to such an episode) is refused
-- here, for the admin panel and Hermes alike, instead of vanishing from the app.
create or replace function public.admin_review(p_kind text, p_ids text[], p_status text)
returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  if current_setting('role', true) is distinct from 'service_role' and not public.is_admin() then
    raise exception 'admins only' using errcode='42501';
  end if;
  if p_status is null or p_status not in ('published','pending_review','rejected')
     or coalesce(cardinality(p_ids),0) = 0 then raise exception 'invalid review' using errcode='22023'; end if;
  if p_status = 'published' and p_kind = 'episode' then
    perform 1 from public.episodes where id = any(p_ids) order by id for update;
    if exists (select 1 from public.episodes e left join public.series s on s.id = e.series_id
                where e.id = any(p_ids) and (e.access <> 'free' or s.exclusive is true)) then
      raise exception 'Free launch: only free episodes of non-exclusive series can be published. Set access to free.'
        using errcode='22023';
    end if;
  elsif p_status = 'published' and p_kind = 'short' then
    perform 1 from public.shorts where id = any(p_ids) order by id for update;
    if exists (select 1 from public.shorts sh
                 left join public.series s on s.id = sh.series_id
                 left join public.episodes e on e.id = sh.episode_id
                 left join public.series es on es.id = e.series_id
                where sh.id = any(p_ids)
                  and (s.exclusive is true or e.access <> 'free' or es.exclusive is true
                       or (sh.episode_id is not null and e.series_id is distinct from sh.series_id))) then
      raise exception 'Free launch: shorts of exclusive series or linked to a restricted episode cannot be published.'
        using errcode='22023';
    end if;
  end if;
  if p_kind = 'episode' then
    update public.episodes set status = p_status where id = any(p_ids)
      and (p_status <> 'published' or media_path is not null or trim(video_url) <> '');
  elsif p_kind = 'short' then
    update public.shorts set status = p_status where id = any(p_ids)
      and (p_status <> 'published' or media_path is not null or trim(video_url) <> '');
  else
    raise exception 'invalid kind' using errcode='22023';
  end if;
  get diagnostics n = row_count;
  if n <> cardinality(p_ids) then
    raise exception 'Check the selection for missing, duplicate or unplayable items' using errcode='22023';
  end if;
  return n;
end $$;
revoke execute on function public.admin_review(text,text[],text) from public, anon;
grant execute on function public.admin_review(text,text[],text) to authenticated, service_role;

-- Agents can issue or withdraw complimentary access, never change a live
-- store subscription. The conflict check and write must be atomic.
create or replace function public.hermes_set_premium(p_user uuid, p_until timestamptz)
returns public.entitlements language plpgsql security definer set search_path = '' as $$
declare v_row public.entitlements;
begin
  if p_until is null then
    -- Ending a gift keeps a paid subscription that is still running.
    update public.entitlements
       set premium_until = greatest(now(), store_until),
           source = case when store_until > now() then 'revenuecat' else 'admin' end,
           updated_at = now()
     where user_id = p_user and source = 'admin' returning * into v_row;
  else
    if p_until <= now() then raise exception 'expiry must be in the future' using errcode = '22023'; end if;
    insert into public.entitlements as e(user_id, premium_until, source, updated_at)
      values (p_user, p_until, 'admin', now())
      on conflict (user_id) do update set premium_until = p_until, source = 'admin', updated_at = now()
      where (e.source = 'admin' or coalesce(e.premium_until <= now(), true))
        and not coalesce(e.store_until > now() and e.store_until >= p_until, false)
      returning * into v_row;
  end if;
  if not found then raise exception 'no editable gift or active store subscription' using errcode = '22023'; end if;
  return v_row;
end $$;
revoke execute on function public.hermes_set_premium(uuid,timestamptz) from public, anon, authenticated;
grant execute on function public.hermes_set_premium(uuid,timestamptz) to service_role;

-- Agents add editors only for real staff accounts: never an anonymous app install
-- or an account without a confirmed e-mail (the admin panel signs in by e-mail).
create or replace function public.hermes_add_editor(p_user uuid)
returns public.admins language plpgsql security definer set search_path = '' as $$
declare v_row public.admins;
begin
  if not exists (select 1 from auth.users u where u.id = p_user and not coalesce(u.is_anonymous, false)
                   and nullif(trim(u.email), '') is not null and u.email_confirmed_at is not null) then
    raise exception 'editors need an account with a confirmed e-mail address' using errcode = '22023';
  end if;
  insert into public.admins (user_id, role) values (p_user, 'editor')
    on conflict (user_id) do nothing returning * into v_row;
  if not found then raise exception 'already an admin' using errcode = '23505'; end if;
  return v_row;
end $$;
revoke execute on function public.hermes_add_editor(uuid) from public, anon, authenticated;
grant execute on function public.hermes_add_editor(uuid) to service_role;

-- ================================================================ Premium-only parts live in Exclusive series
-- Android v1 sells no Premium, and video-token never opens a Premium part with an ad, so
-- a Premium-only part inside a normal series would be a hole in the story on Android.
-- Premium-only content therefore lives only in Exclusive series (series.exclusive): this
-- refuses setting access = 'premium' on a part of a normal series (new parts, a changed
-- access or a move to another series). Older rows are not touched, other edits of them
-- still work, and demo rows (source 'demo', seed.sql) are exempt. Once every platform
-- sells Premium: alter database postgres set kahani.premium_parts_allowed = 'on';
-- (and the Hermes secret PREMIUM_PARTS_ALLOWED=true).
create or replace function public.check_premium_placement() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.access = 'premium'
     and new.source is distinct from 'demo'
     and (tg_op = 'INSERT' or old.access is distinct from 'premium' or old.series_id is distinct from new.series_id)
     and coalesce(current_setting('kahani.premium_parts_allowed', true), '') <> 'on'
     and not exists (select 1 from public.series s where s.id = new.series_id and s.exclusive is true) then
    raise exception 'Premium-only parts belong in an Exclusive series (Android has no Premium): use access ad here'
      using errcode = '23514';
  end if;
  return new;
end $$;
revoke execute on function public.check_premium_placement() from public, anon, authenticated;
drop trigger if exists episodes_premium_placement on public.episodes;
create trigger episodes_premium_placement before insert or update of access, series_id on public.episodes
  for each row execute function public.check_premium_placement();

-- ================================================================ data retention
-- Promised in the privacy policy (docs/legal): rewarded-ad confirmations are kept
-- 30 days and go with the account; guest (anonymous) accounts unused for 12 months
-- are deleted with their data. Run daily by the 'kahani-retention-cleanup' cron
-- (end of this file; docs/LAUNCH_CHECKLIST.md, step 4.5).

-- Rows that store a user id without a foreign key to auth.users go with the user,
-- whichever way the user is deleted (delete-account, guest cleanup, dashboard).
create or replace function public.handle_auth_user_deleted() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.admob_ssv_log where user_id = old.id;
  delete from public.rate_limits where user_id = old.id;
  return old;
end $$;
revoke execute on function public.handle_auth_user_deleted() from public, anon, authenticated;

drop trigger if exists on_auth_user_deleted on auth.users;
create trigger on_auth_user_deleted after delete on auth.users
  for each row execute function public.handle_auth_user_deleted();

-- Deletes guest (anonymous) accounts with no sign of use since now() - p_inactive,
-- oldest first, at most p_limit per call; returns how many. Their app data goes
-- with them (ON DELETE CASCADE + on_auth_user_deleted). A guest counts as used
-- when ANY of these is recent: sign-in, account update, a session refresh (the app
-- refreshes its token while open, with no new sign-in), analytics, My List,
-- progress, likes, ad unlocks, rate-limit hits. Never deleted: accounts that are
-- not anonymous or have an e-mail/phone or a linked sign-in identity, admins, and anyone with Premium or a
-- store subscription still running (or an entitlement changed in the period).
create or replace function public.purge_inactive_guests(p_inactive interval default interval '12 months',
                                                        p_limit int default 5000)
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_cutoff timestamptz;
  n int;
begin
  if p_inactive is null or p_inactive < interval '180 days' then
    raise exception 'inactivity period must be at least 180 days' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 50000 then
    raise exception 'limit must be 1-50000' using errcode = '22023';
  end if;
  v_cutoff := now() - p_inactive;

  with doomed as (
    select u.id from auth.users u
     where u.is_anonymous is true
       and nullif(trim(u.email), '') is null
       and nullif(trim(u.phone::text), '') is null
       -- A linked Google / Apple / phone identity means a real account, whatever the flag says.
       and not exists (select 1 from auth.identities i where i.user_id = u.id and i.provider <> 'anonymous')
       and u.created_at < v_cutoff
       and coalesce(greatest(u.last_sign_in_at, u.updated_at), u.created_at) < v_cutoff
       and not exists (select 1 from auth.sessions s where s.user_id = u.id
                         -- refreshed_at: timestamp without time zone, in UTC; read via jsonb
                         -- so an older Auth schema without the column still works.
                         and greatest(s.created_at, s.updated_at,
                                      (to_jsonb(s) ->> 'refreshed_at')::timestamp at time zone 'UTC') >= v_cutoff)
       and not exists (select 1 from auth.refresh_tokens r where r.user_id = u.id::text
                         and greatest(r.created_at, r.updated_at) >= v_cutoff)
       and not exists (select 1 from public.admins a where a.user_id = u.id)
       and not exists (select 1 from public.entitlements e where e.user_id = u.id
                         and (e.premium_until > now() or e.store_until > now() or e.updated_at >= v_cutoff))
       and not exists (select 1 from public.analytics_users a where a.user_id = u.id
                         and a.last_day >= (v_cutoff at time zone 'Asia/Kolkata')::date)
       and not exists (select 1 from public.user_progress p where p.user_id = u.id and p.updated_at >= v_cutoff)
       and not exists (select 1 from public.user_list l where l.user_id = u.id and l.created_at >= v_cutoff)
       and not exists (select 1 from public.user_likes k where k.user_id = u.id and k.created_at >= v_cutoff)
       and not exists (select 1 from public.ad_unlocks d where d.user_id = u.id and d.created_at >= v_cutoff)
       and not exists (select 1 from public.admob_ssv_log g where g.user_id = u.id and g.created_at >= v_cutoff)
       and not exists (select 1 from public.rate_limits r where r.user_id = u.id and r.window_start >= v_cutoff)
     order by u.created_at
     limit p_limit
     for update of u skip locked
  )
  delete from auth.users u using doomed d
   where u.id = d.id and u.is_anonymous is true;
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.purge_inactive_guests(interval, int) from public, anon, authenticated;
grant execute on function public.purge_inactive_guests(interval, int) to service_role;

-- The daily job: prune rewarded-ad confirmations older than 30 days, rate-limit rows
-- (they include per-user 'view:<kind>:<id>' counters) older than 2 days, analytics
-- totals past their retention (per-part counts 120 days, the rest 400), Supabase
-- Auth's sign-in audit log (it holds IP addresses) older than 90 days, then delete
-- inactive guests. The privacy policy promises these periods, so they no longer
-- depend on the random housekeeping inside hit_rate_limit / analytics_ingest.
-- The audit-log step is skipped (reported as null) when that table is missing or
-- the database role may not touch the auth schema; it never fails the run.
-- Any other error fails the cron run (visible in cron.job_run_details) and the
-- next day's run does it all again.
create or replace function public.retention_cleanup()
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_ssv int;
  v_rl int;
  v_an int;
  v_audit int;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
begin
  delete from public.admob_ssv_log where created_at < now() - interval '30 days';
  get diagnostics v_ssv = row_count;
  delete from public.rate_limits where window_start < now() - interval '2 days';
  get diagnostics v_rl = row_count;
  delete from public.analytics_daily
   where day < v_today - 400
      or (day < v_today - 120 and metric in ('episode_start', 'episode_complete', 'part2_start'));
  get diagnostics v_an = row_count;
  if to_regclass('auth.audit_log_entries') is not null then
    begin
      execute $q$delete from auth.audit_log_entries where created_at < now() - interval '90 days'$q$;
      get diagnostics v_audit = row_count;
    exception when insufficient_privilege or undefined_table or undefined_column then
      v_audit := null;
    end;
  end if;
  return jsonb_build_object('ssv_log_deleted', v_ssv,
                            'rate_limits_deleted', v_rl,
                            'analytics_daily_deleted', v_an,
                            'auth_audit_deleted', v_audit,
                            'guests_deleted', public.purge_inactive_guests(interval '12 months', 5000));
end $$;
revoke execute on function public.retention_cleanup() from public, anon, authenticated;
grant execute on function public.retention_cleanup() to service_role;


-- ================================================================ starter genres
insert into public.genres (id, title, title_en, sort_order) values
  ('mythology',  'पौराणिक',        'Mythology',  1),
  ('suspense',   'रहस्य',          'Suspense',   2),
  ('romance',    'प्रेम कहानियाँ', 'Romance',    3),
  ('facts',      'रोचक तथ्य',      'Facts',      4),
  ('news',       'जानिए',          'Explained',  5),
  ('horror',     'डरावनी',         'Horror',     6),
  ('history',    'इतिहास',         'History',    7),
  ('motivation', 'प्रेरणा',         'Motivation', 8),
  ('devotional', 'भक्ति',          'Devotional', 9)
on conflict (id) do nothing;
-- The 'news' genre is for explainers, not current affairs or breaking news (Play's
-- News policy, the IT Rules news-publisher duties): its labels say so. The id stays
-- 'news' (saved interests and series keep working). Only the untouched starter labels
-- change; an admin's own wording is left alone. The app's own label for this id is in
-- app/lib/l10n/strings.dart.
update public.genres set title = 'जानिए', title_en = 'Explained'
 where id = 'news' and title_en = 'News' and title = 'ख़बरें';

-- ================================================================ REQUIRED at launch: catalog refresh check every minute
-- The public catalog only lists episodes and shorts already released when it was
-- built (no early window). Scheduled content therefore reaches the app only when
-- the catalog is rebuilt. The admin panel re-publishes after every save; this cron
-- covers everything scheduled ahead of time. It checks every minute IN SQL
-- (public.catalog_publish_due(), above) and calls the publish-catalog Edge Function
-- only when something went live, content changed since the last build, or the last
-- publish is 6 h old (fresh views/likes). Idle minutes cost no function call
-- (the old version called it every minute: 43,200 calls a month). A part scheduled
-- for 19:05 is still in the app by about 19:07 (cron + 60 s CDN cache). Each run
-- also trims publish-log rows older than 30 days.
-- Step-by-step (docs/LAUNCH_CHECKLIST.md, step 4):
--   1. Database > Extensions: enable pg_cron and pg_net.
--   2. Store a Supabase SECRET key in Vault ONCE (SQL editor; replace the value). Use
--      Project Settings > API Keys > Secret keys > "default" (sb_secret_...), never the
--      publishable key and not the legacy service_role key (retired in 2027):
--        select vault.create_secret('<sb_secret_...>', 'kahani_secret_key');
--      It goes in the `apikey` header only: sb_secret_ keys are not JWTs, so Supabase
--      rejects them as `Authorization: Bearer`. (Rotating it later:
--        select vault.update_secret((select id from vault.secrets where name = 'kahani_secret_key'), '<new key>');)
--   3. Run (replace <PROJECT_REF>; the same job name replaces an older job. An older job that sent
--      'Authorization: Bearer' with the Vault secret 'kahani_service_role_key' gets 401 once the
--      project has a secret key: do step 2 first, then delete that old secret):
--
-- select cron.schedule('kahani-publish-catalog', '* * * * *', $cron$
--   delete from public.catalog_publish_log where created_at < now() - interval '30 days';
--   select net.http_post(
--     url     := 'https://<PROJECT_REF>.supabase.co/functions/v1/publish-catalog',
--     headers := jsonb_build_object(
--                  'Content-Type', 'application/json',
--                  'apikey', (select decrypted_secret from vault.decrypted_secrets
--                             where name = 'kahani_secret_key')),
--     body    := '{"trigger":"cron"}'::jsonb)
--   where public.catalog_publish_due();
-- $cron$);
--
-- Check it runs: select status, return_message from cron.job_run_details order by start_time desc limit 5;
-- (return_message "1 row" = publish-catalog was called that minute, "0 rows" = nothing to do.)
-- Would it publish right now? select public.catalog_publish_due();

-- ================================================================ REQUIRED at launch: daily retention cleanup
-- Runs public.retention_cleanup() (see "data retention" above) every day at 03:00 IST
-- (21:30 UTC): rewarded-ad confirmations older than 30 days, and guest accounts
-- unused for 12 months with their data. Needs pg_cron only (no pg_net, no key).
-- Step-by-step: docs/LAUNCH_CHECKLIST.md, step 4.5. Run once (the same name replaces it):
--
-- select cron.schedule('kahani-retention-cleanup', '30 21 * * *', $cron$
--   select public.retention_cleanup()
-- $cron$);
--
-- Check it runs (the day after): select status, return_message from cron.job_run_details
--   where jobid = (select jobid from cron.job where jobname = 'kahani-retention-cleanup')
--   order by start_time desc limit 3;
