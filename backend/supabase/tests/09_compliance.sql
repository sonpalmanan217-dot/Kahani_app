-- Store-compliance rules in the database: Premium-only parts only in Exclusive series,
-- review publishes only free episodes of non-exclusive series (free launch),
-- deleting a guest removes everything of theirs, analytics withdrawal, retention periods,
-- and the relabelled 'news' genre.
begin;
select t.setup_users();
insert into public.series (id, genre, title, exclusive) values
  ('plain-series', 'mythology', 'x', false),
  ('vip-series',   'mythology', 'x', true);

-- ---------------------------------------------------------------- Premium-only parts
select t.fails($$insert into public.episodes (id, series_id, episode_number, title, access, source)
                 values ('plain-prem', 'plain-series', 4, 'x', 'premium', 'admin')$$,
               'a Premium-only part of a normal series is refused', 'Exclusive series');
insert into public.episodes (id, series_id, episode_number, title, access, source)
  values ('vip-prem', 'vip-series', 1, 'x', 'premium', 'hermes');
select t.ok(exists (select 1 from public.episodes where id = 'vip-prem'), 'Premium-only part of an Exclusive series is fine');
insert into public.episodes (id, series_id, episode_number, title, access, source)
  values ('plain-ad', 'plain-series', 3, 'x', 'ad', 'admin');
select t.fails($$update public.episodes set access = 'premium' where id = 'plain-ad'$$,
               'switching a normal series part to Premium-only is refused', 'Exclusive series');
select t.fails($$update public.episodes set series_id = 'plain-series', episode_number = 9 where id = 'vip-prem'$$,
               'moving a Premium-only part into a normal series is refused', 'Exclusive series');
-- Older rows from before the rule: other edits still work.
select set_config('kahani.premium_parts_allowed', 'on', true);
insert into public.episodes (id, series_id, episode_number, title, access, source)
  values ('old-prem', 'plain-series', 5, 'x', 'premium', 'admin');
select set_config('kahani.premium_parts_allowed', '', true);
update public.episodes set title = 'renamed', status = 'published' where id = 'old-prem';
select t.ok((select title = 'renamed' from public.episodes where id = 'old-prem'), 'an older Premium row can still be edited');
-- Explicitly exercise legacy fixtures instead of shipping paid sample content.
insert into public.episodes (id, series_id, episode_number, title, access, source)
  values ('legacy-demo-prem', 'plain-series', 6, 'x', 'premium', 'demo');
select t.ok(exists (select 1 from public.episodes where id = 'legacy-demo-prem' and access = 'premium'),
            'older demo fixtures are exempt from production premium placement');

-- ---------------------------------------------------------------- free launch: review publishes only free content
insert into public.episodes (id, series_id, episode_number, title, access, source, video_url) values
  ('launch-free', 'plain-series', 10, 'x', 'free', 'hermes', 'https://x/10.mp4'),
  ('launch-ad',   'plain-series', 11, 'x', 'ad',   'hermes', 'https://x/11.mp4'),
  ('launch-vip',  'vip-series',    2, 'x', 'free', 'hermes', 'https://x/v2.mp4');
insert into public.shorts (id, series_id, episode_id, title, video_url) values
  ('sh-free',  'plain-series', 'launch-free', 'x', 'https://x/s1.mp4'),
  ('sh-plain', 'plain-series', null,          'x', 'https://x/s2.mp4'),
  ('sh-ad',    'plain-series', 'launch-ad',   'x', 'https://x/s3.mp4'),
  ('sh-vip',   'vip-series',   null,          'x', 'https://x/s4.mp4');
insert into public.series (id, genre, title, exclusive) values ('other-series', 'mythology', 'x', false);
insert into public.shorts (id, series_id, episode_id, title, video_url) values
  ('sh-cross', 'other-series', 'launch-free', 'x', 'https://x/s5.mp4');
set local role service_role;
select t.fails($$select public.admin_review('episode', array['launch-free','launch-ad'], 'published')$$,
               'publishing an ad episode is refused (whole batch)', 'Free launch');
select t.fails($$select public.admin_review('episode', array['launch-vip'], 'published')$$,
               'publishing a free episode of an exclusive series is refused', 'Free launch');
select t.fails($$select public.admin_review('episode', array['vip-prem'], 'published')$$,
               'publishing a Premium-only episode is refused', 'Free launch');
select t.ok(public.admin_review('episode', array['launch-free'], 'published') = 1, 'a free episode publishes');
select t.ok(public.admin_review('episode', array['launch-ad', 'launch-vip'], 'rejected') = 2,
            'restricted episodes can still be rejected or sent back to review');
select t.fails($$select public.admin_review('short', array['sh-ad'], 'published')$$,
               'a short linked to an ad episode is refused', 'Free launch');
select t.fails($$select public.admin_review('short', array['sh-vip'], 'published')$$,
               'a short of an exclusive series is refused', 'Free launch');
select t.fails($$select public.admin_review('short', array['sh-cross'], 'published')$$,
               'a short linked to an episode of another series is refused', 'Free launch');
select t.ok(public.admin_review('short', array['sh-free', 'sh-plain'], 'published') = 2,
            'shorts of a normal series, unlinked or linked to a free episode, publish');
reset role;
select t.ok((select status from public.episodes where id = 'launch-ad') = 'rejected'
            and (select status from public.shorts where id = 'sh-ad') <> 'published',
            'refused rows did not go live');

-- ---------------------------------------------------------------- a guest deletes their data
insert into auth.users (id, is_anonymous, created_at) values ('00000000-0000-0000-0000-000000000901', true, now());
insert into public.entitlements (user_id, premium_until, source)
  values ('00000000-0000-0000-0000-000000000901', now() + interval '30 days', 'admin');   -- a gift to the guest
insert into public.ad_unlocks (user_id, episode_id) values ('00000000-0000-0000-0000-000000000901', 'plain-ad');
insert into public.analytics_users (user_id, first_day, last_day)
  values ('00000000-0000-0000-0000-000000000901', current_date, current_date);
insert into public.user_progress (user_id, episode_id, position_sec) values ('00000000-0000-0000-0000-000000000901', 'plain-ad', 5);
insert into public.rate_limits (user_id, bucket, window_start, hits)
  values ('00000000-0000-0000-0000-000000000901', 'view:episode:plain-ad', now(), 1);
-- What the delete-account function does (Auth admin API deletes the user row).
delete from auth.users where id = '00000000-0000-0000-0000-000000000901';
select t.ok(not exists (select 1 from public.entitlements where user_id = '00000000-0000-0000-0000-000000000901')
            and not exists (select 1 from public.ad_unlocks where user_id = '00000000-0000-0000-0000-000000000901')
            and not exists (select 1 from public.analytics_users where user_id = '00000000-0000-0000-0000-000000000901')
            and not exists (select 1 from public.user_progress where user_id = '00000000-0000-0000-0000-000000000901')
            and not exists (select 1 from public.rate_limits where user_id = '00000000-0000-0000-0000-000000000901'),
            'deleting a guest removes their Premium gift, unlocks, analytics, progress and view counters');

-- ---------------------------------------------------------------- "Share usage data" off
insert into public.analytics_users (user_id, first_day, last_day) values
  ('00000000-0000-0000-0000-000000000004', current_date - 3, current_date),
  ('00000000-0000-0000-0000-000000000003', current_date - 3, current_date);
set local role anon;
select set_config('request.jwt.claim.sub', '', true);
select t.fails('select public.analytics_forget()', 'anon cannot call analytics_forget');
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true);  -- a guest
select t.ok(public.analytics_forget(), 'a guest deletes their own analytics record');
select t.ok(not public.analytics_forget(), 'a second call finds nothing');
reset role;
select t.ok(not exists (select 1 from public.analytics_users where user_id = '00000000-0000-0000-0000-000000000004'),
            'the record is gone');
select t.ok(exists (select 1 from public.analytics_users where user_id = '00000000-0000-0000-0000-000000000003'),
            'other viewers'' records stay');

-- ---------------------------------------------------------------- retention periods
insert into public.rate_limits (user_id, bucket, window_start, hits) values
  ('00000000-0000-0000-0000-000000000003', 'view:episode:x', now() - interval '3 days', 1),
  ('00000000-0000-0000-0000-000000000003', 'view:episode:y', now() - interval '1 hour', 1);
insert into public.analytics_daily (day, metric, dim, count) values
  (current_date - 500, 'dau', '', 1),
  (current_date - 200, 'episode_start', 's#1', 1),
  (current_date - 200, 'dau', '', 1),
  (current_date - 10, 'episode_start', 's#1', 1)
on conflict do nothing;
set local role service_role;
select (public.retention_cleanup()) as res \gset
reset role;
select t.ok((:'res'::jsonb ->> 'rate_limits_deleted')::int >= 1, 'retention_cleanup reports rate-limit rows');
select t.ok(not exists (select 1 from public.rate_limits where bucket = 'view:episode:x')
            and exists (select 1 from public.rate_limits where bucket = 'view:episode:y'),
            'per-user view counters are kept about 2 days, every day (not by chance)');
select t.ok(not exists (select 1 from public.analytics_daily where day = current_date - 500)
            and not exists (select 1 from public.analytics_daily where day = current_date - 200 and metric = 'episode_start')
            and exists (select 1 from public.analytics_daily where day = current_date - 200 and metric = 'dau')
            and exists (select 1 from public.analytics_daily where day = current_date - 10 and metric = 'episode_start'),
            'analytics totals: per-part 120 days, the rest 400 days');
select t.ok(:'res'::jsonb ? 'auth_audit_deleted', 'the auth audit-log step reports (null when not available)');

-- Supabase Auth audit log with IP addresses: 90 days.
create table if not exists auth.audit_log_entries (id uuid primary key default gen_random_uuid(),
  payload json, created_at timestamptz, ip_address varchar(64) default '');
insert into auth.audit_log_entries (payload, created_at) values ('{}', now() - interval '100 days'), ('{}', now() - interval '5 days');
set local role service_role;
select (public.retention_cleanup()) as res2 \gset
reset role;
select t.ok((:'res2'::jsonb ->> 'auth_audit_deleted')::int = 1, 'sign-in audit log older than 90 days is deleted');
select t.ok((select count(*) = 1 from auth.audit_log_entries), 'recent sign-in audit entries stay');

-- ---------------------------------------------------------------- the 'news' genre
select t.ok((select title_en = 'Explained' and title = 'जानिए' from public.genres where id = 'news'),
            'the news genre is labelled Explained (no current-affairs promise)');
-- The relabel only touches the untouched starter labels (schema.sql re-runs keep an admin's own).
update public.genres set title_en = 'My label' where id = 'news';
update public.genres set title = 'जानिए', title_en = 'Explained'
 where id = 'news' and title_en = 'News' and title = 'ख़बरें';
select t.ok((select title_en = 'My label' from public.genres where id = 'news'), 'an admin''s own label is kept');
rollback;
