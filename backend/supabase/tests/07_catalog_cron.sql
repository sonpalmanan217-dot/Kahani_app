-- The every-minute catalog cron calls publish-catalog only when it is due
-- (public.catalog_publish_due()): something went live or changed since the last
-- build, or the last publish is 6 h old. Idle minutes cost no Edge Function call.
begin;
select t.setup_users();

-- ---- who may run it
set local role anon;
select t.fails('select public.catalog_publish_due()', 'anon cannot run the due check');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select t.fails('select public.catalog_publish_due()', 'even an owner cannot run the due check from the app');
set local request.jwt.claim.sub = '';
reset role;
select t.ok(has_function_privilege('service_role', 'public.catalog_publish_due(interval,interval)', 'execute'),
            'service role (and the cron) may run the due check');
select t.ok((select prosecdef and 'search_path=""' = any(proconfig) from pg_proc
              where oid = 'public.catalog_publish_due(interval,interval)'::regprocedure),
            'catalog_publish_due is security definer with a fixed search_path');

-- ---- a quiet library: everything edited and released a day ago (triggers off so
-- updated_at keeps the value we set)
set local session_replication_role = replica;
update public.genres   set updated_at = now() - interval '1 day';
update public.series   set updated_at = now() - interval '1 day', hidden = false;
update public.episodes set updated_at = now() - interval '1 day',
                           publish_at = least(publish_at, now() - interval '1 day');
update public.shorts   set updated_at = now() - interval '1 day',
                           publish_at = least(publish_at, now() - interval '1 day');
set local session_replication_role = origin;
delete from public.catalog_publish_log;

select id as sid from public.series order by id limit 1 \gset
select id as sid2 from public.series where id <> :'sid' order by id limit 1 \gset
select coalesce(max(episode_number), 0) + 100 as epn from public.episodes where series_id = :'sid' \gset

-- ---- no publish yet / only failures / too old
select t.ok(public.catalog_publish_due(), 'no publish logged yet: due');
insert into public.catalog_publish_log (trigger, ok, built_at, created_at, error)
  values ('cron', false, now() - interval '1 minute', now() - interval '1 minute', 'R2 503');
select t.ok(public.catalog_publish_due(), 'only a failed publish: due (retries every minute)');

insert into public.catalog_publish_log (trigger, ok, built_at, created_at)
  values ('admin', true, now(), now());
select t.ok(not public.catalog_publish_due(), 'just published, nothing new: not due');

delete from public.catalog_publish_log;
insert into public.catalog_publish_log (trigger, ok, built_at, created_at)
  values ('cron', true, now() - interval '7 hours', now() - interval '7 hours');
select t.ok(public.catalog_publish_due(), 'last publish 7 h ago: due (views/likes refresh, safety net)');
select t.ok(not public.catalog_publish_due(interval '1 day'), 'p_refresh is honoured');
insert into public.catalog_publish_log (trigger, ok, built_at, created_at)
  values ('cron', false, now() - interval '1 minute', now() - interval '1 minute');
select t.ok(public.catalog_publish_due(), 'a newer FAILED publish does not count as published');

-- From here on: last good build 10 minutes ago.
delete from public.catalog_publish_log;
insert into public.catalog_publish_log (trigger, ok, built_at, created_at)
  values ('cron', true, now() - interval '10 minutes', now() - interval '10 minutes' + interval '3 seconds');
select t.ok(not public.catalog_publish_due(), 'built 10 min ago, nothing new since: not due');

-- ---- scheduled episodes (inserted long ago, so only publish_at matters)
insert into public.episodes (id, series_id, episode_number, title, status, publish_at, media_path, created_at, updated_at)
  values ('cron-ep-live', :'sid', :epn, 'E', 'published', now() - interval '2 minutes',
          'v/cron-ep-live/1/master.m3u8', now() - interval '1 day', now() - interval '1 day');
select t.ok(public.catalog_publish_due(), 'a scheduled episode went live since the build: due');

update public.episodes set publish_at = now() - interval '11 minutes' where id = 'cron-ep-live';
set local session_replication_role = replica;
update public.episodes set updated_at = now() - interval '1 day' where id = 'cron-ep-live';
set local session_replication_role = origin;
select t.ok(not public.catalog_publish_due(), 'released before the build (already in the catalog): not due');

set local session_replication_role = replica;
update public.episodes set publish_at = now() + interval '1 minute' where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'still scheduled in the future: not due');
update public.episodes set publish_at = now() where id = 'cron-ep-live';
select t.ok(public.catalog_publish_due(), 'publish_at = now() counts (window is (built_at, now()])');
update public.episodes set status = 'pending_review' where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'not approved: not due');
update public.episodes set status = 'published', media_path = null, video_url = '' where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'no video yet (not in the catalog): not due');
update public.episodes set video_url = 'https://cdn.example.com/legacy.mp4' where id = 'cron-ep-live';
select t.ok(public.catalog_publish_due(), 'a legacy mp4 episode counts as a video');
update public.series set hidden = true where id = :'sid';
select t.ok(not public.catalog_publish_due(), 'episode of a hidden series: not due');
update public.series set hidden = false where id = :'sid';
update public.episodes set publish_at = now() - interval '1 day' where id = 'cron-ep-live';
set local session_replication_role = origin;
select t.ok(not public.catalog_publish_due(), 'back to quiet');

-- ---- scheduled shorts
insert into public.shorts (id, series_id, title, status, publish_at, media_path, created_at, updated_at)
  values ('cron-sh-live', :'sid2', 'S', 'published', now() - interval '30 seconds',
          's/cron-sh-live/1/master.m3u8', now() - interval '1 day', now() - interval '1 day');
select t.ok(public.catalog_publish_due(), 'a scheduled short went live since the build: due');
set local session_replication_role = replica;
update public.series set hidden = true where id = :'sid2';
select t.ok(not public.catalog_publish_due(), 'short of a hidden series: not due');
update public.series set hidden = false, updated_at = now() - interval '1 day' where id = :'sid2';
update public.shorts set status = 'rejected' where id = 'cron-sh-live';
select t.ok(not public.catalog_publish_due(), 'rejected short: not due');
update public.shorts set publish_at = now() - interval '1 day', status = 'published' where id = 'cron-sh-live';
set local session_replication_role = origin;

-- ---- a log row from before built_at existed: created_at minus a minute
delete from public.catalog_publish_log;
insert into public.catalog_publish_log (trigger, ok, created_at) values ('cron', true, now() - interval '30 seconds');
select t.ok(not public.catalog_publish_due(), 'old-style log row, nothing new: not due');
set local session_replication_role = replica;
update public.episodes set publish_at = now() - interval '70 seconds' where id = 'cron-ep-live';
select t.ok(public.catalog_publish_due(), 'old-style log row: a part released in the minute before it still counts');
update public.episodes set publish_at = now() - interval '1 day' where id = 'cron-ep-live';
set local session_replication_role = origin;
delete from public.catalog_publish_log;
insert into public.catalog_publish_log (trigger, ok, built_at, created_at)
  values ('cron', true, now() - interval '10 minutes', now() - interval '10 minutes');

-- ---- content edits since the build (Hermes approvals, SQL fixes, a closed admin tab)
set local session_replication_role = replica;
update public.episodes set updated_at = now() - interval '20 seconds' where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'an edit 20 s ago waits for the admin panel''s own publish (grace)');
update public.episodes set updated_at = now() - interval '2 minutes' where id = 'cron-ep-live';
select t.ok(public.catalog_publish_due(), 'an edit 2 min ago that nobody published: due');
select t.ok(public.catalog_publish_due(interval '6 hours', interval '0 seconds') and
            not public.catalog_publish_due(interval '6 hours', interval '5 minutes'), 'p_grace is honoured');
update public.episodes set updated_at = now() - interval '1 day' where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'quiet again');
update public.genres set updated_at = now() - interval '5 minutes' where id = (select min(id) from public.genres);
select t.ok(public.catalog_publish_due(), 'a genre edit counts');
update public.genres set updated_at = now() - interval '1 day';
update public.series set updated_at = now() - interval '5 minutes' where id = :'sid';
select t.ok(public.catalog_publish_due(), 'a series edit counts (e.g. un-hiding a series)');
update public.series set updated_at = now() - interval '1 day';
update public.shorts set updated_at = now() - interval '5 minutes' where id = 'cron-sh-live';
select t.ok(public.catalog_publish_due(), 'a short edit counts');
update public.shorts set updated_at = now() - interval '1 day';
set local session_replication_role = origin;
-- views/likes never bump updated_at (content_changed()), so counters alone stay quiet
update public.episodes set views = views + 1, likes = likes + 1 where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'a view/like does not make the catalog due');
-- an edit through the normal trigger is caught once the grace has passed
update public.episodes set title = 'E2' where id = 'cron-ep-live';
select t.ok(not public.catalog_publish_due(), 'fresh edit (updated_at = now()): inside the grace');
select t.ok(public.catalog_publish_due(interval '6 hours', interval '0 seconds'), 'fresh edit: due once the grace is over');
set local session_replication_role = replica;
update public.episodes set updated_at = now() - interval '1 day' where id = 'cron-ep-live';
set local session_replication_role = origin;

-- ---- the documented cron body calls the function only when due (fake pg_net + Vault)
create schema if not exists net;
create schema if not exists vault;
create table if not exists vault.decrypted_secrets (name text, decrypted_secret text);
insert into vault.decrypted_secrets values ('kahani_secret_key', 'sb_secret_cron-test-key');
create temp table http_calls (url text, headers jsonb, body jsonb);
create or replace function net.http_post(url text, headers jsonb, body jsonb) returns bigint
language plpgsql as $$
begin
  insert into http_calls values (url, headers, body);
  return 1;
end $$;

-- exactly the statements of the cron job in schema.sql / LAUNCH_CHECKLIST step 4
insert into public.catalog_publish_log (trigger, ok, built_at, created_at)
  values ('cron', true, now() - interval '40 days', now() - interval '40 days');
delete from public.catalog_publish_log where created_at < now() - interval '30 days';
select net.http_post(
  url     := 'https://proj.supabase.co/functions/v1/publish-catalog',
  headers := jsonb_build_object(
               'Content-Type', 'application/json',
               'apikey', (select decrypted_secret from vault.decrypted_secrets
                          where name = 'kahani_secret_key')),
  body    := '{"trigger":"cron"}'::jsonb)
where public.catalog_publish_due();
select t.ok((select count(*) from public.catalog_publish_log where created_at < now() - interval '30 days') = 0,
            'cron still trims publish-log rows older than 30 days');
select t.ok((select count(*) from http_calls) = 0, 'idle minute: the cron makes no function call');

set local session_replication_role = replica;
update public.episodes set publish_at = now() - interval '1 minute' where id = 'cron-ep-live';
set local session_replication_role = origin;
select net.http_post(
  url     := 'https://proj.supabase.co/functions/v1/publish-catalog',
  headers := jsonb_build_object(
               'Content-Type', 'application/json',
               'apikey', (select decrypted_secret from vault.decrypted_secrets
                          where name = 'kahani_secret_key')),
  body    := '{"trigger":"cron"}'::jsonb)
where public.catalog_publish_due();
select t.ok((select count(*) from http_calls) = 1, 'a part went live: exactly one call');
select t.ok((select body = '{"trigger":"cron"}'::jsonb and headers ->> 'apikey' = 'sb_secret_cron-test-key'
               from http_calls), 'the call carries the cron trigger and the secret key in apikey');
select t.ok((select not (headers ? 'Authorization') from http_calls),
            'no Authorization header: an sb_secret_ key is not a JWT');

-- after publish-catalog logs its build, the next minute is quiet again
insert into public.catalog_publish_log (trigger, ok, built_at, created_at) values ('cron', true, now(), now());
select t.ok(not public.catalog_publish_due(), 'after that publish is logged: not due');

rollback;
