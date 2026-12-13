-- Data retention: rewarded-ad log pruning, data removed with the account, and the
-- guest cleanup that must only ever delete unused anonymous accounts.
begin;
select t.setup_users();
select id as ep from public.episodes order by id limit 1 \gset

-- ---- who may run it
set local role anon;
select t.fails('select public.purge_inactive_guests()', 'anon cannot purge guests');
select t.fails('select public.retention_cleanup()', 'anon cannot run the cleanup');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select t.fails('select public.purge_inactive_guests()', 'even an owner cannot purge guests from the app');
select t.fails('select public.retention_cleanup()', 'even an owner cannot run the cleanup from the app');
set local request.jwt.claim.sub = '';
reset role;
select t.ok(not has_function_privilege('authenticated', 'public.purge_inactive_guests(interval,int)', 'execute'),
            'authenticated has no execute on purge_inactive_guests');
select t.ok(has_function_privilege('service_role', 'public.retention_cleanup()', 'execute'),
            'service role may run the cleanup');
select t.ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc
              where oid = 'public.purge_inactive_guests(interval,int)'::regprocedure),
            'purge_inactive_guests is security definer with a fixed search_path');
select t.fails($$select public.purge_inactive_guests(interval '30 days')$$, 'short inactivity period refused', 'at least 180 days');
select t.fails($$select public.purge_inactive_guests(interval '12 months', 0)$$, 'zero limit refused', 'limit');

-- ---- accounts: g* are guests, created two years ago unless noted
insert into auth.users (id, email, phone, is_anonymous, created_at, last_sign_in_at, updated_at) values
  ('00000000-0000-0000-0000-000000000101', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- gone: unused
  ('00000000-0000-0000-0000-000000000102', null, null, true,  now() - interval '3 years', null, null),                                         -- gone: never signed in again
  ('00000000-0000-0000-0000-000000000103', null, null, true,  now() - interval '1 month', now() - interval '1 month', now() - interval '1 month'), -- new guest
  ('00000000-0000-0000-0000-000000000104', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- session refreshed
  ('00000000-0000-0000-0000-000000000105', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- session updated
  ('00000000-0000-0000-0000-000000000106', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- refresh token
  ('00000000-0000-0000-0000-000000000107', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- Premium running
  ('00000000-0000-0000-0000-000000000108', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- store sub running
  ('00000000-0000-0000-0000-000000000109', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- entitlement changed lately
  ('00000000-0000-0000-0000-000000000110', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- analytics
  ('00000000-0000-0000-0000-000000000111', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- progress
  ('00000000-0000-0000-0000-000000000112', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- My List
  ('00000000-0000-0000-0000-000000000113', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- like
  ('00000000-0000-0000-0000-000000000114', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- ad unlock
  ('00000000-0000-0000-0000-000000000115', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- rate limit hit
  ('00000000-0000-0000-0000-000000000116', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- admin
  ('00000000-0000-0000-0000-000000000117', null, null, true,  now() - interval '2 years', now() - interval '2 months', now() - interval '2 years'), -- signed in lately
  ('00000000-0000-0000-0000-000000000118', 'kept@example.com', null, true, now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'), -- has e-mail
  ('00000000-0000-0000-0000-000000000119', 'real@example.com', null, false, now() - interval '5 years', now() - interval '5 years', now() - interval '5 years'), -- real account
  ('00000000-0000-0000-0000-000000000120', null, '919800000120', false, now() - interval '5 years', null, null),                               -- phone account
  ('00000000-0000-0000-0000-000000000121', null, null, false, now() - interval '5 years', null, null),                                       -- not anonymous
  ('00000000-0000-0000-0000-000000000122', null, null, true,  now() - interval '2 years', now() - interval '2 years', now() - interval '2 years'); -- linked Google identity
insert into auth.identities (provider_id, user_id, provider, created_at)
  values ('google-122', '00000000-0000-0000-0000-000000000122', 'google', now() - interval '2 years');

-- Old data of the unused guest (all of it must go with it).
insert into public.user_progress (user_id, episode_id, position_sec, updated_at)
  values ('00000000-0000-0000-0000-000000000101', :'ep', 30, now() - interval '2 years');
insert into public.user_list (user_id, series_id, created_at)
  values ('00000000-0000-0000-0000-000000000101', 'any-series', now() - interval '2 years');
insert into public.analytics_users (user_id, first_day, last_day)
  values ('00000000-0000-0000-0000-000000000101', current_date - 730, current_date - 700);
insert into public.ad_unlocks (user_id, episode_id, created_at)
  values ('00000000-0000-0000-0000-000000000101', :'ep', now() - interval '2 years');
insert into public.entitlements (user_id, premium_until, source, updated_at)
  values ('00000000-0000-0000-0000-000000000101', now() - interval '20 months', 'revenuecat', now() - interval '20 months');
insert into public.admob_ssv_log (transaction_id, user_id, episode_id, created_at)
  values ('tx-101', '00000000-0000-0000-0000-000000000101', :'ep', now() - interval '2 years');
insert into public.rate_limits (user_id, bucket, window_start, hits)
  values ('00000000-0000-0000-0000-000000000101', 'likes', now() - interval '2 years', 1);
insert into auth.sessions (id, user_id, created_at, updated_at, refreshed_at)
  values ('00000000-0000-0000-0000-0000000001a1', '00000000-0000-0000-0000-000000000101',
          now() - interval '2 years', now() - interval '2 years', (now() - interval '2 years') at time zone 'UTC');
insert into auth.refresh_tokens (user_id, created_at, updated_at, session_id)
  values ('00000000-0000-0000-0000-000000000101', now() - interval '2 years', now() - interval '2 years',
          '00000000-0000-0000-0000-0000000001a1');

-- Recent activity of the kept guests.
insert into auth.sessions (user_id, created_at, updated_at, refreshed_at) values
  ('00000000-0000-0000-0000-000000000104', now() - interval '2 years', now() - interval '2 years', (now() - interval '3 days') at time zone 'UTC'),
  ('00000000-0000-0000-0000-000000000105', now() - interval '2 years', now() - interval '1 month', null);
insert into auth.refresh_tokens (user_id, created_at, updated_at)
  values ('00000000-0000-0000-0000-000000000106', now() - interval '10 months', now() - interval '10 months');
insert into public.entitlements (user_id, premium_until, store_until, source, updated_at) values
  ('00000000-0000-0000-0000-000000000107', now() + interval '1 month', null, 'admin', now() - interval '2 years'),
  ('00000000-0000-0000-0000-000000000108', now() - interval '1 day', now() + interval '6 months', 'revenuecat', now() - interval '2 years'),
  ('00000000-0000-0000-0000-000000000109', now() - interval '1 month', null, 'revenuecat', now() - interval '3 months');
insert into public.analytics_users (user_id, first_day, last_day)
  values ('00000000-0000-0000-0000-000000000110', current_date - 730, current_date - 5);
insert into public.user_progress (user_id, episode_id, updated_at)
  values ('00000000-0000-0000-0000-000000000111', :'ep', now() - interval '6 months');
insert into public.user_list (user_id, series_id, created_at)
  values ('00000000-0000-0000-0000-000000000112', 'any-series', now() - interval '6 months');
insert into public.user_likes (user_id, episode_id, created_at)
  values ('00000000-0000-0000-0000-000000000113', :'ep', now() - interval '6 months');
insert into public.ad_unlocks (user_id, episode_id, created_at)
  values ('00000000-0000-0000-0000-000000000114', :'ep', now() - interval '6 months');
insert into public.rate_limits (user_id, bucket, window_start, hits)
  values ('00000000-0000-0000-0000-000000000115', 'video_token', now() - interval '1 hour', 3);
insert into public.admins (user_id, role) values ('00000000-0000-0000-0000-000000000116', 'editor');

-- ---- guest cleanup
set local role service_role;
select t.ok(public.purge_inactive_guests(interval '12 months', 1) = 1, 'the limit caps one run');
select t.ok(not exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000102'),
            'oldest unused guest goes first');
select t.ok(public.purge_inactive_guests() = 1, 'second run deletes the other unused guest');
select t.ok(public.purge_inactive_guests() = 0, 'nothing left to delete: a re-run is a no-op');
reset role;

select t.ok(not exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000101'), 'unused guest deleted');
select t.ok(not exists (select 1 from public.profiles where id = '00000000-0000-0000-0000-000000000101'), 'its profile is gone');
select t.ok(not exists (select 1 from public.user_progress where user_id = '00000000-0000-0000-0000-000000000101')
            and not exists (select 1 from public.user_list where user_id = '00000000-0000-0000-0000-000000000101')
            and not exists (select 1 from public.ad_unlocks where user_id = '00000000-0000-0000-0000-000000000101')
            and not exists (select 1 from public.entitlements where user_id = '00000000-0000-0000-0000-000000000101')
            and not exists (select 1 from public.analytics_users where user_id = '00000000-0000-0000-0000-000000000101'),
            'its progress, list, unlocks, expired entitlement and analytics row are gone');
select t.ok(not exists (select 1 from public.admob_ssv_log where user_id = '00000000-0000-0000-0000-000000000101'),
            'its rewarded-ad log rows are gone (no foreign key: trigger)');
select t.ok(not exists (select 1 from public.rate_limits where user_id = '00000000-0000-0000-0000-000000000101'),
            'its rate-limit rows are gone (no foreign key: trigger)');
select t.ok(not exists (select 1 from auth.sessions where user_id = '00000000-0000-0000-0000-000000000101')
            and not exists (select 1 from auth.refresh_tokens where user_id = '00000000-0000-0000-0000-000000000101'),
            'its sessions and refresh tokens are gone');

select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000103'), 'kept: guest younger than 12 months');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000104'), 'kept: session refreshed lately (no new sign-in)');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000105'), 'kept: session updated lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000106'), 'kept: refresh token issued lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000107'), 'kept: Premium still running');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000108'), 'kept: store subscription still running');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000109'), 'kept: entitlement changed within 12 months');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000110'), 'kept: app used lately (analytics)');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000111'), 'kept: watched lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000112'), 'kept: added to My List lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000113'), 'kept: liked lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000114'), 'kept: unlocked by ad lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000115'), 'kept: played a video lately (rate limit)');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000116'), 'kept: admin');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000117'), 'kept: signed in lately');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000118'), 'kept: anonymous flag but has an e-mail');
select t.ok(exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000122'), 'kept: anonymous flag but a linked Google identity');
select t.ok((select count(*) = 3 from auth.users where id in ('00000000-0000-0000-0000-000000000119',
               '00000000-0000-0000-0000-000000000120', '00000000-0000-0000-0000-000000000121')),
            'kept: non-anonymous accounts, however old');
select t.ok((select count(*) = 4 from auth.users where id::text like '00000000-0000-0000-0000-00000000000_'),
            'kept: the test fixture users');
select t.ok((select count(*) = 1 from auth.users where id::text like '00000000-0000-0000-0000-0000000000a_'),
            'kept: the migrated v3 account');

-- A guest goes once its last activity is 12 months old.
update public.analytics_users set last_day = current_date - 400 where user_id = '00000000-0000-0000-0000-000000000110';
select t.ok(public.purge_inactive_guests() = 1, 'one more guest to delete once its activity is 12 months old');
select t.ok(not exists (select 1 from auth.users where id = '00000000-0000-0000-0000-000000000110'),
            'that guest is the one whose last activity is now older than 12 months');

-- ---- rewarded-ad log: 30 days, and removed with the account
insert into public.admob_ssv_log (transaction_id, user_id, episode_id, created_at) values
  ('tx-old',   '00000000-0000-0000-0000-000000000119', :'ep', now() - interval '31 days'),
  ('tx-29d',   '00000000-0000-0000-0000-000000000119', :'ep', now() - interval '29 days'),
  ('tx-other', '00000000-0000-0000-0000-000000000003', :'ep', now() - interval '1 day'),
  ('tx-null',  null, null, now() - interval '40 days');
insert into public.rate_limits (user_id, bucket, window_start, hits)
  values ('00000000-0000-0000-0000-000000000119', 'likes', now(), 1);
set local role service_role;
select (public.retention_cleanup()) as res \gset
reset role;
select t.ok((:'res'::jsonb ->> 'ssv_log_deleted')::int = 2 and :'res'::jsonb ? 'guests_deleted',
            'retention_cleanup prunes rows older than 30 days and reports guests');
select t.ok(exists (select 1 from public.admob_ssv_log where transaction_id = 'tx-29d')
            and not exists (select 1 from public.admob_ssv_log where transaction_id in ('tx-old', 'tx-null')),
            'rewarded-ad log keeps 30 days');

delete from auth.users where id = '00000000-0000-0000-0000-000000000119';
select t.ok(not exists (select 1 from public.admob_ssv_log where user_id = '00000000-0000-0000-0000-000000000119')
            and not exists (select 1 from public.rate_limits where user_id = '00000000-0000-0000-0000-000000000119'),
            'deleting an account removes its rewarded-ad log and rate-limit rows');
select t.ok(exists (select 1 from public.admob_ssv_log where transaction_id = 'tx-other'),
            'other users'' rewarded-ad log rows stay');
select t.ok((select count(*) = 2 from pg_indexes where tablename = 'admob_ssv_log'
               and indexname in ('admob_ssv_log_created_idx', 'admob_ssv_log_user_idx')),
            'rewarded-ad log is indexed for pruning and account deletion');
rollback;
