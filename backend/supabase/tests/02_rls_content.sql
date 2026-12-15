-- Content tables: anon reads published only and can't write; viewers can't write;
-- admins read everything and write.
begin;
select t.setup_users();
-- These fixtures include Premium-only parts of normal series, as databases from before the
-- Exclusive-only rule have (09_premium_placement.sql tests the rule itself).
select set_config('kahani.premium_parts_allowed', 'on', true);
update public.series set hidden = true where id = 'legacy-series';
insert into public.episodes (id, series_id, episode_number, title, status, publish_at)
values ('future-ep', 'mahabharat-untold', 99, 'भविष्य', 'published', now() + interval '3 days');
insert into public.shorts (id, series_id, title, status, publish_at)
values ('future-short', 'mahabharat-untold', 'x', 'published', now() + interval '1 hour');
-- Legacy public-mp4 rows (video_url) for premium/ad content, and content of a hidden series.
insert into public.episodes (id, series_id, episode_number, title, status, publish_at, access, video_url) values
  ('legacy-prem', 'mahabharat-untold', 97, 'x', 'published', now() - interval '1 day', 'premium', 'https://cdn.example/p.mp4'),
  ('legacy-ad',   'mahabharat-untold', 96, 'x', 'published', now() - interval '1 day', 'ad',      'https://cdn.example/a.mp4'),
  ('legacy-free', 'mahabharat-untold', 95, 'x', 'published', now() - interval '1 day', 'free',    'https://cdn.example/f.mp4'),
  ('legacy-soon', 'mahabharat-untold', 94, 'x', 'published', now() + interval '2 hours', 'free',  'https://cdn.example/e.mp4'),
  ('hidden-ep',   'legacy-series',     90, 'x', 'published', now() - interval '1 day', 'free',    ''),
  ('soon-hls',    'mahabharat-untold', 93, 'x', 'published', now() + interval '2 hours', 'premium', '');
insert into public.shorts (id, series_id, title, status, publish_at)
values ('hidden-short', 'legacy-series', 'x', 'published', now() - interval '1 hour');

-- Demo seed rows are legacy (public video_url): anon sees only the free, released ones.
select set_config('t.demo_public', (select count(*) from public.episodes where source = 'demo' and status = 'published'
  and access = 'free' and publish_at <= now())::text, true);
select t.ok(not exists (select 1 from public.episodes e join public.series s on s.id = e.series_id
                        where e.source = 'demo' and (e.access <> 'free' or s.exclusive)),
            'the launch seed contains only free episodes and non-exclusive series');
select t.ok(current_setting('t.demo_public')::int = 47, '47 free demo episodes released, one still scheduled');

-- ---------------------------------------------------------------- anon
set local role anon;
select set_config('request.jwt.claim.sub', '', true);
select t.ok((select count(*) from public.genres) = 9, 'anon reads genres');
select t.ok((select count(*) from public.series) = 10, 'anon reads series, hidden series excluded');
select t.ok((select count(*) from public.episodes where id = 'legacy-ep-02') = 0, 'anon: pending episode hidden');
select t.ok((select count(*) from public.episodes where id = 'future-ep') = 0, 'anon: episode days ahead hidden');
select t.ok((select count(*) from public.episodes where source = 'demo') = current_setting('t.demo_public')::int,
            'anon: legacy demo rows visible only when free + released');
select t.ok(exists (select 1 from public.episodes where id = 'mahabharat-untold-11')
            and not exists (select 1 from public.episodes where id = 'mahabharat-untold-12'),
            'anon sees released part 11 but not the scheduled free part 12');
select t.ok((select count(*) from public.shorts where id = 'future-short') = 0, 'anon: future short hidden');
select t.ok((select count(*) from public.episodes where id in ('legacy-prem', 'legacy-ad', 'legacy-soon')) = 0,
            'anon: legacy public video_url of premium / ad / not-yet-out episodes is not readable');
select t.ok((select count(*) from public.episodes where id = 'legacy-free') = 1, 'anon: released free legacy row listed');
select t.ok((select count(*) from public.episodes where id = 'soon-hls') = 0, 'anon: HLS episode 2 h ahead hidden (no early access)');
select t.ok((select count(*) from public.episodes where id = 'hidden-ep') = 0, 'anon: episode of hidden series hidden');
select t.ok((select count(*) from public.shorts where id = 'hidden-short') = 0, 'anon: short of hidden series hidden');
select t.fails($$insert into public.genres (id, title) values ('x', 'x')$$, 'anon cannot insert genre');
select t.fails($$insert into public.episodes (id, series_id, episode_number, title) values ('x', 'mahabharat-untold', 98, 'x')$$,
               'anon cannot insert episode');
select t.ok(t.rows($$update public.episodes set title = 'hacked' where id = 'mahabharat-untold-01'$$) = 0,
            'anon update touches nothing');
select t.ok(t.rows($$delete from public.series where id = 'mahabharat-untold'$$) = 0, 'anon delete touches nothing');
select t.fails($$select * from public.profiles$$, 'anon cannot read profiles');
select t.fails($$select * from public.entitlements$$, 'anon cannot read entitlements');
select t.fails($$select * from public.media_jobs$$, 'anon cannot read media_jobs');
select t.fails($$select public.bump_view('mahabharat-untold-01')$$, 'anon cannot bump views');
select t.ok(public.is_admin() = false, 'anon is not admin');
reset role;

-- ---------------------------------------------------------------- viewer (not admin)
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select t.ok((select count(*) from public.episodes where id = 'legacy-ep-02') = 0, 'viewer: pending hidden');
select t.ok((select count(*) from public.series where id = 'legacy-series') = 0, 'viewer: hidden series hidden');
select t.ok((select count(*) from public.episodes where id in ('hidden-ep', 'legacy-prem')) = 0,
            'viewer: hidden-series episode and legacy premium URL not readable');
select t.fails($$insert into public.genres (id, title) values ('x', 'x')$$, 'viewer cannot insert genre');
select t.fails($$insert into public.shorts (id, series_id, title) values ('x', 'mahabharat-untold', 'x')$$,
               'viewer cannot insert short');
select t.ok(t.rows($$update public.episodes set status = 'rejected' where id = 'mahabharat-untold-01'$$) = 0,
            'viewer update touches nothing');
select t.ok(t.rows($$delete from public.genres where id = 'news'$$) = 0, 'viewer delete touches nothing');
select t.ok((select count(*) from public.media_jobs) = 0, 'viewer sees no media jobs');
select t.fails($$insert into public.media_jobs (kind, target_id, incoming_key) values ('episode', 'x', 'incoming/x.mp4')$$,
               'viewer cannot create media jobs');
select t.ok((select count(*) from public.catalog_publish_log) = 0, 'viewer sees no publish log');
select t.ok((select count(*) from public.admins) = 0, 'viewer sees no admins');
select t.fails($$insert into public.admins (user_id, role) values ('00000000-0000-0000-0000-000000000003', 'owner')$$,
               'viewer cannot make self admin');
select t.ok(public.is_admin() = false, 'viewer is not admin');
reset role;

-- ---------------------------------------------------------------- editor (admin)
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select t.ok(public.is_admin() and not public.is_owner(), 'editor is admin, not owner');
select t.ok((select count(*) from public.episodes where id in ('legacy-ep-02', 'future-ep')) = 2,
            'admin reads pending + far-future episodes');
select t.ok((select count(*) from public.shorts where id = 'future-short') = 1, 'admin reads future shorts');
select t.ok((select count(*) from public.series where id = 'legacy-series') = 1, 'admin reads hidden series');
insert into public.genres (id, title, title_en, sort_order) values ('comedy', 'कॉमेडी', 'Comedy', 10);
select t.ok((select count(*) from public.genres where id = 'comedy') = 1, 'admin inserts genre');
update public.genres set sort_order = 0 where id = 'comedy';
insert into public.series (id, genre, title) values ('new-series', 'comedy', 'नई');
insert into public.episodes (id, series_id, episode_number, title, access, media_path, media_ver, publish_at)
values ('new-series-01', 'new-series', 1, 'एक', 'premium', 'v/new-series-01/a1b2/master.m3u8', 'a1b2',
        now() + interval '2 hours');
select t.ok((select status = 'pending_review' and video_url = '' from public.episodes where id = 'new-series-01'),
            'admin creates episode (defaults pending, empty video_url)');
select t.ok(t.rows($$update public.episodes set status = 'published', featured = true, instagram_part2 = true
                      where id = 'new-series-01'$$) = 1, 'admin publishes episode');
select t.ok(t.rows($$update public.episodes set status = 'published' where status = 'pending_review'$$) >= 1,
            'admin bulk-approves review queue');
insert into public.shorts (id, series_id, episode_id, title, media_path)
values ('new-short', 'new-series', 'new-series-01', 'झलक', 's/new-short/v1/master.m3u8');
insert into public.media_jobs (kind, target_id, incoming_key, status)
values ('episode', 'new-series-01', 'incoming/0d8f.mp4', 'uploading');
select t.ok(t.rows($$update public.media_jobs set status = 'queued' where target_id = 'new-series-01'$$) = 1,
            'admin queues media job');
select t.ok(t.rows($$delete from public.shorts where id = 'new-short'$$) = 1, 'admin deletes short');
select t.ok(t.rows($$delete from public.episodes where id = 'future-ep'$$) = 1, 'admin deletes episode');
select t.fails($$insert into public.admins (user_id, role) values ('00000000-0000-0000-0000-000000000003', 'editor')$$,
               'editor cannot add admins');
select t.ok((select count(*) from public.admins) = 2, 'admin sees all admins');
reset role;

-- ---------------------------------------------------------------- owner
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select t.ok(public.is_owner(), 'owner is owner');
insert into public.admins (user_id, role) values ('00000000-0000-0000-0000-000000000003', 'editor');
select t.ok((select count(*) from public.admins) = 3, 'owner adds editor');
select t.ok(t.rows($$delete from public.admins where user_id = '00000000-0000-0000-0000-000000000003'$$) = 1,
            'owner removes editor');
select t.ok(t.rows($$delete from public.admins where user_id = '00000000-0000-0000-0000-000000000001'$$) = 0,
            'owner cannot remove self');
select t.ok(public.admin_add('EDITOR@example.com', 'editor') = '00000000-0000-0000-0000-000000000002',
            'admin_add by e-mail (case-insensitive)');
select t.fails($$select public.admin_add('nobody@example.com')$$, 'admin_add unknown e-mail fails', 'no user');
reset role;

-- service role bypasses RLS
set local role service_role;
select t.ok((select count(*) from public.episodes where id = 'legacy-ep-02') = 1, 'service role reads everything');
reset role;

-- ---------------------------------------------------------------- exclusive (Premium-only) series
-- Its legacy public mp4 rows are never listed as free; HLS rows are listed (video-token decides).
insert into public.series (id, genre, title, exclusive) values ('excl-series', 'mythology', 'x', true);
insert into public.episodes (id, series_id, episode_number, title, status, publish_at, access, video_url) values
  ('excl-legacy-free', 'excl-series', 1, 'x', 'published', now() - interval '1 day', 'free', 'https://cdn.example/x.mp4'),
  ('excl-hls-free',    'excl-series', 2, 'x', 'published', now() - interval '1 day', 'free', '');
set local role anon;
select set_config('request.jwt.claim.sub', '', true);
select t.ok((select exclusive from public.series where id = 'excl-series'), 'anon sees the exclusive flag');
select t.ok((select count(*) from public.episodes where id = 'excl-legacy-free') = 0,
            'anon: legacy public video_url of an exclusive series is not readable, even when free');
select t.ok((select count(*) from public.episodes where id = 'excl-hls-free') = 1, 'anon: exclusive HLS episode listed');
reset role;
select t.ok((select count(*) from public.episodes where id = 'legacy-free') = 1, 'non-exclusive free legacy row untouched');
rollback;
