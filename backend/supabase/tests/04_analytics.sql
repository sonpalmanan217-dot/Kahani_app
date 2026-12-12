-- Analytics rollups: ingest (service role) and admin-only reads.
begin;
select t.setup_users();
create temp table v as select (now() at time zone 'Asia/Kolkata')::date as today;
grant select on v to public;

-- ---------------------------------------------------------------- ingest (as service role / superuser)
-- Viewer …03 first seen 8 days ago, back the next day and on day 7.
select t.ok(public.analytics_ingest('00000000-0000-0000-0000-000000000003', 'b1',
  jsonb_build_array(jsonb_build_object('day', (select today from v), 'metric', 'ad_unlock', 'dim', '', 'n', 2)),
  array[(select today - 8 from v), (select today - 7 from v)], 'referrer',
  jsonb_build_array(jsonb_build_object('day', (select today - 8 from v), 'step', 'insta'),
                    jsonb_build_object('day', (select today - 8 from v), 'step', 'ad'),     -- before part2: ignored
                    jsonb_build_object('day', (select today - 7 from v), 'step', 'part2'))) = 'ok',
  'ingest ok');
select t.ok(public.analytics_ingest('00000000-0000-0000-0000-000000000003', 'b1',
  jsonb_build_array(jsonb_build_object('day', (select today from v), 'metric', 'ad_unlock', 'dim', '', 'n', 2)),
  array[(select today from v)]) = 'duplicate', 'the same batch id again is ignored');
select t.ok(public.analytics_ingest('00000000-0000-0000-0000-000000000003', 'b2',
  jsonb_build_array(jsonb_build_object('day', (select today from v), 'metric', 'ad_unlock', 'dim', '', 'n', 1),
                    jsonb_build_object('day', (select today from v), 'metric', 'ad_unlock', 'dim', '', 'n', 1),
                    jsonb_build_object('day', (select today - 30 from v), 'metric', 'ad_unlock', 'dim', '', 'n', 50)),
  array[(select today - 7 from v), (select today - 1 from v)], 'organic',
  jsonb_build_array(jsonb_build_object('day', (select today - 1 from v), 'step', 'premium'))) = 'ok',
  'second batch ok');

select t.ok((select count from public.analytics_daily where metric = 'ad_unlock' and day = (select today from v)) = 4,
            'counters add up (duplicate rows in one batch summed)');
select t.ok(not exists (select 1 from public.analytics_daily where day = (select today - 30 from v)),
            'days far in the past are dropped');
select t.ok((select count(*) from public.analytics_daily where metric = 'new_users') = 1
            and (select day from public.analytics_daily where metric = 'new_users') = (select today - 8 from v),
            'new user counted once, on the first day');
select t.ok((select sum(count) from public.analytics_daily where metric = 'dau') = 3, 'one active-day count per day');
select t.ok((select count from public.analytics_daily where metric = 'ret_d1') = 1
            and (select count from public.analytics_daily where metric = 'ret_d7') = 1
            and (select day from public.analytics_daily where metric = 'ret_d7') = (select today - 8 from v),
            'D1 and D7 retention on the first day''s row');
select t.ok((select string_agg(dim, ',' order by dim) from public.analytics_daily where metric = 'install_source') = 'referrer',
            'install source counted once');
select t.ok((select string_agg(dim, ',' order by dim) from public.analytics_daily where metric = 'funnel') = 'insta,part2,premium',
            'funnel steps in order; ad before part 2 is not counted');
select t.ok((select funnel from public.analytics_users where user_id = '00000000-0000-0000-0000-000000000003') = 11,
            'funnel bits stored');
select t.ok(public.analytics_ingest(null, '', jsonb_build_array(jsonb_build_object(
  'day', (select today from v), 'metric', 'premium_purchase', 'dim', 'paid', 'n', 1))) = 'ok',
  'server-side counts without a user');
select t.ok(not exists (select 1 from public.analytics_users where user_id is null), 'no user row for server counts');

-- ---------------------------------------------------------------- viewer: no access
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select t.ok((select count(*) from public.analytics_daily) = 0, 'viewer reads no analytics');
select t.fails($$select * from public.analytics_users$$, 'viewer cannot read analytics users');
select t.fails($$insert into public.analytics_daily (day, metric, count) values (current_date, 'dau', 99)$$,
               'viewer cannot write analytics');
select t.fails($$select public.analytics_ingest('00000000-0000-0000-0000-000000000003', 'x', '[]')$$,
               'viewer cannot call analytics_ingest');
select t.fails($$select public.admin_analytics(30)$$, 'viewer cannot call admin_analytics', 'admins only');

-- ---------------------------------------------------------------- admin
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select t.ok((select count(*) from public.analytics_daily) > 0, 'admin reads analytics');
select t.ok(jsonb_array_length(public.admin_analytics(30)->'days') = 30, 'admin_analytics: one row per day');
select t.ok((public.admin_analytics(7)->'days'->6->>'ad_unlock')::int = 4, 'today''s ad unlocks');
select t.ok((public.admin_analytics(7)->'days'->6->>'premium_purchase:paid')::int = 1, 'premium split by source');
select t.ok((public.admin_analytics(30)->'funnel'->>'insta')::int = 1, 'funnel totals');
select t.ok((public.admin_analytics(30)->'retention'->0->>'d7')::int = 1, 'retention rows');
select t.ok(jsonb_array_length(public.admin_analytics(500)->'days') = 120, 'window capped at 120 days');
reset role;

-- ---------------------------------------------------------------- per-series drop-off
select public.analytics_ingest('00000000-0000-0000-0000-000000000004', 'c1',
  jsonb_build_array(
    jsonb_build_object('day', (select today from v), 'metric', 'episode_start', 'dim', 'last-train#1', 'n', 10),
    jsonb_build_object('day', (select today from v), 'metric', 'episode_start', 'dim', 'last-train#2', 'n', 6),
    jsonb_build_object('day', (select today from v), 'metric', 'episode_complete', 'dim', 'last-train#1', 'n', 8),
    jsonb_build_object('day', (select today from v), 'metric', 'episode_start', 'dim', 'x9fake#77', 'n', 1),
    jsonb_build_object('day', (select today from v), 'metric', 'episode_complete', 'dim', 'last-train#999', 'n', 1)),
  array[(select today from v)]);
select t.ok(not exists (select 1 from public.analytics_daily where dim in ('x9fake#77', 'last-train#999')),
            'made-up episode ids add no rows');
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', true);
select t.ok((public.admin_analytics(7)->'series'->0->>'id') = 'last-train'
            and (public.admin_analytics(7)->'series'->0->'parts'->1->>'starts')::int = 6
            and (public.admin_analytics(7)->'series'->0->'parts'->0->>'completes')::int = 8,
            'starts and completes per part');
reset role;

-- Account deletion removes the user row (counts stay).
delete from auth.users where id = '00000000-0000-0000-0000-000000000004';
select t.ok(not exists (select 1 from public.analytics_users where user_id = '00000000-0000-0000-0000-000000000004'),
            'deleting the account deletes its analytics row');
rollback;
