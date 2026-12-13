-- hit_rate_limit_n: video-token's Shorts batch counts every token it signs.
begin;
select t.setup_users();
\set u '00000000-0000-0000-0000-000000000004'

set local role anon;
select t.fails($$select public.hit_rate_limit_n('00000000-0000-0000-0000-000000000004', 'x', 3600, 10, 1)$$,
               'anon cannot touch rate limits');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000004';
select t.fails($$select public.hit_rate_limit_n('00000000-0000-0000-0000-000000000004', 'x', 3600, 10, 1)$$,
               'a viewer cannot reset or inflate their own limit');
set local request.jwt.claim.sub = '';
reset role;
select t.ok(has_function_privilege('service_role', 'public.hit_rate_limit_n(uuid,text,int,int,int)', 'execute'),
            'service role may call hit_rate_limit_n');

select t.ok(public.hit_rate_limit_n(:'u', 'video_token_short', 3600, 25, 10), 'batch of 10: 10/25');
select t.ok((select hits from public.rate_limits where user_id = :'u' and bucket = 'video_token_short') = 10,
            'a batch of 10 counts 10 hits');
select t.ok(public.hit_rate_limit(:'u', 'video_token_short', 3600, 25), 'a single token after it: 11/25');
select t.ok(public.hit_rate_limit_n(:'u', 'video_token_short', 3600, 25, 10), 'second batch: 21/25');
select t.ok(not public.hit_rate_limit_n(:'u', 'video_token_short', 3600, 25, 10), 'third batch would be 31/25: refused');
select t.ok(not public.hit_rate_limit(:'u', 'video_token_short', 3600, 25), 'singles share the same bucket: refused too');
select t.ok(public.hit_rate_limit_n(:'u', 'other', 3600, 25, 1), 'other buckets are separate');
select t.fails($$select public.hit_rate_limit_n('00000000-0000-0000-0000-000000000004', 'x', 3600, 10, 0)$$,
               'zero hits refused', 'hits must be');
select t.fails($$select public.hit_rate_limit_n('00000000-0000-0000-0000-000000000004', 'x', 3600, 10, 101)$$,
               'more than 100 hits refused', 'hits must be');
rollback;
