-- Kahani app content schema for Supabase (Postgres).
-- Run once in Supabase: Dashboard > SQL Editor > New query > paste > Run.
--
-- The app reads these tables with the public ANON key (read-only, published rows only).
-- Hermes writes with the SERVICE ROLE key, which stays on the Hermes server only.

create table if not exists public.series (
  id           text primary key,                 -- e.g. 'ramayan'
  page         text not null check (page in ('katha_untold', 'ansuni_kathayein')),
  title        text not null,                    -- Hindi title
  title_latin  text not null default '',         -- Hinglish, used by search
  description  text not null default '',
  poster_url   text not null default '',          -- series artwork (vertical 9:16 jpg/webp)
  sort_order   int  not null default 0,
  created_at   timestamptz not null default now()
);

create table if not exists public.episodes (
  id               text primary key,             -- e.g. 'ramayan-05' (also used in share links)
  page             text not null check (page in ('katha_untold', 'ansuni_kathayein')),
  series_id        text references public.series(id) on delete set null,
  episode_number   int,
  title            text not null,
  title_latin      text not null default '',
  summary          text not null default '',
  video_url        text not null,                -- full story, mp4 (H.264/AAC) or HLS .m3u8
  duration_sec     int  not null default 0,
  poster_url       text not null default '',     -- thumbnail shown before the video plays
  aspect_ratio     real not null default 0.5625, -- width/height: 0.5625 = 9:16 reel, 1.7778 = 16:9
  tags             text[] not null default '{}',
  premium_only     boolean not null default false,
  publish_at       timestamptz not null default now(),
  -- Hermes uploads as 'pending_review'; you flip to 'published' to approve.
  status           text not null default 'pending_review'
                   check (status in ('pending_review', 'published', 'rejected')),
  source           text not null default 'hermes',
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create index if not exists episodes_feed_idx on public.episodes (status, publish_at desc);
create index if not exists episodes_series_idx on public.episodes (series_id, episode_number);

-- Keep updated_at fresh.
create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;
drop trigger if exists episodes_touch on public.episodes;
create trigger episodes_touch before update on public.episodes
  for each row execute function public.touch_updated_at();

-- Row level security: anyone may READ series and PUBLISHED episodes; nobody may write
-- with the anon key. (The service role key bypasses RLS, which is what Hermes uses.)
alter table public.series   enable row level security;
alter table public.episodes enable row level security;

drop policy if exists "public read series" on public.series;
create policy "public read series" on public.series for select using (true);

drop policy if exists "public read published episodes" on public.episodes;
create policy "public read published episodes" on public.episodes
  for select using (status = 'published' and publish_at <= now() + interval '1 day');

-- Public storage bucket for videos and posters (files are public by URL).
-- For many viewers, host videos on a video CDN instead and pass --video-url (see README).
insert into storage.buckets (id, name, public)
values ('media', 'media', true)
on conflict (id) do nothing;

-- Starter series (edit freely).
insert into public.series (id, page, title, title_latin, description, sort_order) values
  ('ramayan',        'katha_untold',     'रामायण की अनकही कथाएँ', 'Ramayan ki ankahi kathayein', 'रामायण के वो प्रसंग जो अक्सर छूट जाते हैं।', 1),
  ('mahabharat',     'katha_untold',     'महाभारत: अनसुने योद्धा', 'Mahabharat anasune yoddha',  'कुरुक्षेत्र के वो योद्धा जिनकी कहानी कम सुनी गई।', 2),
  ('devi_kathayein', 'ansuni_kathayein', 'देवी की कथाएँ',          'Devi ki kathayein',          'शक्ति के रूपों की अनसुनी कहानियाँ।', 3),
  ('shiv_puran',     'ansuni_kathayein', 'शिव पुराण',              'Shiv Puran',                 'सृष्टि, शिव और शक्ति की पूरी कथा।', 4)
on conflict (id) do nothing;

-- Upgrading from the earlier audio version of this schema? Run once:
-- alter table public.series   rename column cover_url to poster_url;
-- alter table public.episodes rename column audio_url to video_url;
-- alter table public.episodes rename column cover_url to poster_url;
-- alter table public.episodes drop column if exists teaser_video_url;
-- alter table public.episodes add column if not exists aspect_ratio real not null default 0.5625;
