-- Kahani app content schema for Supabase (Postgres), v3.
-- Run once in Supabase: Dashboard > SQL Editor > New query > paste > Run.
-- Safe to re-run (create if not exists / add column if not exists).
--
-- The app reads these tables with the public ANON key (read-only, published rows only).
-- Hermes writes with the SERVICE ROLE key, which stays on the Hermes server only.
-- Field meanings: docs/CONTENT_CONTRACT.md.

-- ---------------------------------------------------------------- genres
create table if not exists public.genres (
  id          text primary key,                    -- 'mythology', 'suspense', ...
  title       text not null,                       -- Hindi: 'पौराणिक'
  title_en    text not null default '',            -- English: 'Mythology'
  art         text not null default '',            -- tile image URL (9:16)
  sort_order  int  not null default 0
);

-- ---------------------------------------------------------------- series
create table if not exists public.series (
  id              text primary key,                -- 'mahabharat-untold'
  genre           text not null references public.genres(id),
  title           text not null,                   -- Hindi
  title_en        text not null default '',
  description     text not null default '',
  description_en  text not null default '',
  poster_url      text not null default '',        -- vertical 9:16 jpg/webp
  trailer_url     text not null default '',        -- optional mp4/HLS
  total_episodes  int  not null default 0,         -- planned count ("40 episodes"); 0 = count published
  app_only        boolean not null default false,  -- "APP ONLY" badge
  new_ep_daily    boolean not null default false,  -- "NEW EP DAILY" badge
  views           bigint not null default 0,
  tags            text[] not null default '{}',
  sort_order      int  not null default 0,
  created_at      timestamptz not null default now()
);

-- ---------------------------------------------------------------- episodes
create table if not exists public.episodes (
  id               text primary key,               -- 'mahabharat-untold-09' (used in share links)
  series_id        text not null references public.series(id) on delete cascade,
  episode_number   int  not null,
  title            text not null,                  -- Hindi
  title_en         text not null default '',
  summary          text not null default '',
  summary_en       text not null default '',
  cliffhanger      text not null default '',       -- end-screen teaser
  cliffhanger_en   text not null default '',
  app_code         text unique,                    -- 'K482' shown on the Instagram reel (null = none)
  part_label       text not null default '',       -- 'भाग 2'
  part_label_en    text not null default '',       -- 'Part 2'
  access           text not null default 'free' check (access in ('free', 'ad', 'premium')),
  likes            bigint not null default 0,
  video_url        text not null,                  -- HLS .m3u8 or mp4 (H.264/AAC, faststart)
  clip_url         text not null default '',       -- optional 15 s clip for sharing
  duration_sec     int  not null default 0,
  poster_url       text not null default '',
  aspect_ratio     real not null default 0.5625,
  tags             text[] not null default '{}',
  publish_at       timestamptz not null default now(),
  -- Hermes uploads as 'pending_review'; you flip to 'published' to approve.
  status           text not null default 'pending_review'
                   check (status in ('pending_review', 'published', 'rejected')),
  source           text not null default 'hermes',
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  constraint app_code_format check (app_code is null or app_code ~ '^K[0-9]{2,5}$'),
  unique (series_id, episode_number)
);

create index if not exists episodes_feed_idx   on public.episodes (status, publish_at desc);
create index if not exists episodes_series_idx on public.episodes (series_id, episode_number);

-- ---------------------------------------------------------------- shorts
create table if not exists public.shorts (
  id            text primary key,
  series_id     text not null references public.series(id) on delete cascade,
  episode_id    text references public.episodes(id) on delete set null,
  title         text not null,
  title_en      text not null default '',
  caption       text not null default '',
  caption_en    text not null default '',
  video_url     text not null,                     -- short vertical clip (mp4/HLS)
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

create index if not exists shorts_feed_idx on public.shorts (status, publish_at desc);

-- Keep updated_at fresh.
create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists episodes_touch on public.episodes;
create trigger episodes_touch before update on public.episodes
  for each row execute function public.touch_updated_at();
drop trigger if exists shorts_touch on public.shorts;
create trigger shorts_touch before update on public.shorts
  for each row execute function public.touch_updated_at();

-- ---------------------------------------------------------------- row level security
-- Anyone may READ genres, series, published episodes (up to 1 day early, for
-- Premium early access) and published shorts. Nobody may write with the anon key.
alter table public.genres   enable row level security;
alter table public.series   enable row level security;
alter table public.episodes enable row level security;
alter table public.shorts   enable row level security;

drop policy if exists "public read genres" on public.genres;
create policy "public read genres" on public.genres for select using (true);

drop policy if exists "public read series" on public.series;
create policy "public read series" on public.series for select using (true);

drop policy if exists "public read published episodes" on public.episodes;
create policy "public read published episodes" on public.episodes
  for select using (status = 'published' and publish_at <= now() + interval '1 day');

drop policy if exists "public read published shorts" on public.shorts;
create policy "public read published shorts" on public.shorts
  for select using (status = 'published' and publish_at <= now());

-- Public storage bucket for videos and posters (files are public by URL).
-- For many viewers, host videos on a video CDN (HLS) and pass --video-url.
insert into storage.buckets (id, name, public)
values ('media', 'media', true)
on conflict (id) do nothing;

-- ---------------------------------------------------------------- starter genres
insert into public.genres (id, title, title_en, sort_order) values
  ('mythology',  'पौराणिक',        'Mythology',  1),
  ('suspense',   'रहस्य',          'Suspense',   2),
  ('romance',    'प्रेम कहानियाँ', 'Romance',    3),
  ('facts',      'रोचक तथ्य',      'Facts',      4),
  ('news',       'ख़बरें',          'News',       5),
  ('horror',     'डरावनी',         'Horror',     6),
  ('history',    'इतिहास',         'History',    7),
  ('motivation', 'प्रेरणा',         'Motivation', 8),
  ('devotional', 'भक्ति',          'Devotional', 9)
on conflict (id) do nothing;

-- ---------------------------------------------------------------- upgrading from v2
-- If you ran the earlier (v2) schema, run this block once INSTEAD of the
-- create-table statements above failing silently on existing tables:
--
-- alter table public.series   add column if not exists genre text references public.genres(id);
-- update public.series set genre = 'mythology' where genre is null;
-- alter table public.series   alter column genre set not null;
-- alter table public.series   rename column title_latin to title_en;
-- alter table public.series   add column if not exists description_en text not null default '';
-- alter table public.series   add column if not exists trailer_url    text not null default '';
-- alter table public.series   add column if not exists total_episodes int  not null default 0;
-- alter table public.series   add column if not exists app_only       boolean not null default false;
-- alter table public.series   add column if not exists new_ep_daily   boolean not null default false;
-- alter table public.series   add column if not exists views          bigint not null default 0;
-- alter table public.series   add column if not exists tags           text[] not null default '{}';
-- alter table public.series   drop column if exists page;
-- alter table public.episodes rename column title_latin to title_en;
-- alter table public.episodes add column if not exists summary_en     text not null default '';
-- alter table public.episodes add column if not exists cliffhanger    text not null default '';
-- alter table public.episodes add column if not exists cliffhanger_en text not null default '';
-- alter table public.episodes add column if not exists app_code       text unique;
-- alter table public.episodes add column if not exists part_label     text not null default '';
-- alter table public.episodes add column if not exists part_label_en  text not null default '';
-- alter table public.episodes add column if not exists access         text not null default 'free'
--   check (access in ('free', 'ad', 'premium'));
-- update public.episodes set access = 'premium' where premium_only;
-- alter table public.episodes drop column if exists premium_only;
-- alter table public.episodes add column if not exists likes    bigint not null default 0;
-- alter table public.episodes add column if not exists clip_url text not null default '';
-- alter table public.episodes drop column if exists page;
-- (episodes without a series: create a series per page and set series_id/episode_number first)
