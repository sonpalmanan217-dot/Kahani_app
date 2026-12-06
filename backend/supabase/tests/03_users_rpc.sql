-- Users see only their own rows; RPCs (views, likes, admin helpers, job claim).
begin;
select t.setup_users();
select t.ok((select count(*) from public.profiles where id in ('00000000-0000-0000-0000-000000000003',
                                                              '00000000-0000-0000-0000-000000000004')) = 2,
            'profiles auto-created for new auth users (incl. anonymous)');
select t.ok((select phone = '919811112222' from public.profiles where id = '00000000-0000-0000-0000-000000000003'),
            'profile phone copied');
update auth.users set phone = '919833334444' where id = '00000000-0000-0000-0000-000000000004';
select t.ok((select phone = '919833334444' from public.profiles where id = '00000000-0000-0000-0000-000000000004'),
            'phone linked later (OTP upgrade) is copied to profile');

-- server-side rows (as service role / superuser)
insert into public.entitlements (user_id, premium_until, source)
values ('00000000-0000-0000-0000-000000000003', now() + interval '30 days', 'revenuecat'),
       ('00000000-0000-0000-0000-000000000004', now() - interval '1 day', 'revenuecat');
insert into public.ad_unlocks (user_id, episode_id, source)
values ('00000000-0000-0000-0000-000000000003', 'mahabharat-untold-11', 'ssv'),
       ('00000000-0000-0000-0000-000000000004', 'last-train-04', 'client');

-- ---------------------------------------------------------------- viewer U (…03)
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select t.ok((select count(*) from public.profiles) = 1, 'user reads only own profile');
update public.profiles set display_name = 'Asha', language = 'en', interests = '{mythology,horror}';
select t.ok((select display_name = 'Asha' from public.profiles), 'user updates own profile');
select t.ok(t.rows($$update public.profiles set display_name = 'x' where id = '00000000-0000-0000-0000-000000000004'$$) = 0,
            'user cannot update someone else''s profile');
select t.fails($$update public.profiles set id = '00000000-0000-0000-0000-000000000004'$$, 'user cannot move own profile id');
select t.fails($$update public.profiles set phone = '919999999999'$$, 'user cannot change the phone on own profile');
select t.ok((select phone = '919811112222' from public.profiles), 'profile phone still the verified one');

select t.ok((select count(*) from public.entitlements) = 1, 'user reads only own entitlement');
select t.ok(public.is_premium(), 'is_premium() true for active entitlement');
select t.fails($$insert into public.entitlements (user_id, premium_until, source)
                 values ('00000000-0000-0000-0000-000000000003', now() + interval '1 year', 'admin')$$,
               'user cannot grant self premium');
select t.ok(t.rows($$update public.entitlements set premium_until = now() + interval '9 years'$$) = 0,
            'user cannot extend own premium');
select t.ok((select count(*) from public.ad_unlocks) = 1, 'user reads only own ad unlocks');
select t.fails($$insert into public.ad_unlocks (user_id, episode_id) values ('00000000-0000-0000-0000-000000000003', 'last-train-04')$$,
               'user cannot unlock ads by insert');
select t.fails($$select * from public.rate_limits$$, 'user cannot read rate limits');
select t.fails($$select public.hit_rate_limit('00000000-0000-0000-0000-000000000003', 'x', 60, 1)$$,
               'user cannot call hit_rate_limit');
select t.fails($$select * from public.claim_media_job()$$, 'user cannot claim media jobs');
select t.fails($$select * from public.admin_find_users('9811')$$, 'user cannot search users', 'admins only');
select t.fails($$select public.admin_set_premium('00000000-0000-0000-0000-000000000003', now() + interval '1 year')$$,
               'user cannot call admin_set_premium', 'admins only');

-- library sync (user_id defaults to auth.uid())
insert into public.user_list (series_id) values ('mahabharat-untold'), ('last-train');
insert into public.user_progress (episode_id, position_sec, completed) values ('mahabharat-untold-01', 42, false)
on conflict (user_id, episode_id) do update set position_sec = excluded.position_sec, updated_at = now();
insert into public.user_progress (episode_id, position_sec, completed) values ('mahabharat-untold-01', 96, true)
on conflict (user_id, episode_id) do update set position_sec = excluded.position_sec,
  completed = excluded.completed, updated_at = now();
select t.ok((select position_sec = 96 and completed from public.user_progress), 'progress upsert');
select t.fails($$insert into public.user_list (user_id, series_id) values ('00000000-0000-0000-0000-000000000004', 'x')$$,
               'user cannot write someone else''s list');
select t.fails($$insert into public.user_likes (user_id, episode_id) values ('00000000-0000-0000-0000-000000000003', 'x')$$,
               'likes only via toggle_like');

-- views: once per user per episode per window
reset role;
select views as v0 from public.episodes where id = 'mahabharat-untold-01' \gset
select views as s0 from public.series where id = 'mahabharat-untold' \gset
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select t.ok(public.bump_view('mahabharat-untold-01') = :v0 + 1, 'bump_view +1');
select t.ok(public.bump_view('mahabharat-untold-01') = :v0 + 1, 'second view in window not counted');
select t.ok(public.bump_view('sh-ravan', 'short') >= 1, 'bump_view for shorts');
select t.fails($$select public.bump_view('legacy-ep-02')$$, 'bump_view on unpublished fails', 'not found');
select t.fails($$select public.bump_view('mahabharat-untold-01', 'movie')$$, 'bump_view bad kind', 'bad kind');

-- likes toggle
reset role;
select likes as l0 from public.episodes where id = 'mahabharat-untold-01' \gset
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
select t.ok(public.toggle_like('mahabharat-untold-01') = jsonb_build_object('liked', true, 'likes', :l0 + 1), 'like');
select t.ok((select count(*) from public.user_likes) = 1, 'like recorded for user');
select t.ok(public.toggle_like('mahabharat-untold-01') = jsonb_build_object('liked', false, 'likes', :l0), 'unlike');
select t.ok((public.toggle_like('sh-ravan', 'short') ->> 'liked')::boolean, 'like a short');
reset role;
select t.ok((select views from public.series where id = 'mahabharat-untold') = :s0 + 1, 'series views aggregated');

-- ---------------------------------------------------------------- viewer V (…04) sees none of U's rows
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true);
select t.ok((select count(*) from public.user_list) = 0 and (select count(*) from public.user_progress) = 0
            and (select count(*) from public.user_likes) = 0, 'other user sees none of U''s library');
select t.ok(t.rows($$delete from public.user_list$$) = 0, 'other user cannot delete U''s list');
select t.ok(public.is_premium() = false, 'expired entitlement is not premium');
select t.ok(public.is_premium('00000000-0000-0000-0000-000000000003') = false, 'cannot probe another user''s premium');
reset role;

-- rate limit: likes capped per hour
select t.ok(public.hit_rate_limit('00000000-0000-0000-0000-000000000004', 'ad_claim', 86400, 2), 'ad claim 1/2');
select t.ok(public.hit_rate_limit('00000000-0000-0000-0000-000000000004', 'ad_claim', 86400, 2), 'ad claim 2/2');
select t.ok(public.hit_rate_limit('00000000-0000-0000-0000-000000000004', 'ad_claim', 86400, 2) = false,
            'ad claim 3 over daily limit');

-- ---------------------------------------------------------------- admin helpers
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select t.ok((select count(*) from public.admin_find_users('98111')) = 1, 'admin finds user by phone digits');
select t.ok((select count(*) from public.admin_find_users('+91 98111 12222')) = 1, 'phone search ignores formatting');
select t.ok((select premium_source = 'revenuecat' from public.admin_find_users('00000000-0000-0000-0000-000000000003')),
            'admin finds user by id with entitlement');
select t.ok((select count(*) from public.admin_find_users('owner@')) = 1, 'admin finds user by e-mail');
select t.ok((public.admin_set_premium('00000000-0000-0000-0000-000000000004', now() + interval '1 year')).source = 'admin',
            'admin grants complimentary premium');
select t.ok((select count(*) from public.entitlements) = 2, 'admin reads all entitlements');
select t.ok((public.admin_set_premium('00000000-0000-0000-0000-000000000004', null)).premium_until <= now(),
            'admin revokes premium');
select t.ok((select count(*) from public.profiles) >= 4, 'admin reads all profiles');
insert into public.media_jobs (kind, target_id, incoming_key, status) values
  ('episode', 'mahabharat-untold-01', 'incoming/1.mp4', 'queued'),
  ('episode', 'mahabharat-untold-02', 'incoming/2.mp4', 'uploading');
reset role;

-- packager (service role) claims jobs
set local role service_role;
select t.ok((select target_id = 'mahabharat-untold-01' and status = 'processing' and attempts = 1
               from public.claim_media_job('test-worker')), 'service role claims queued job');
select t.ok((select count(*) from public.claim_media_job('test-worker')) = 0, 'uploading job not claimable');
insert into public.catalog_publish_log (trigger, ok, version, bytes, counts) values ('hermes', true, 'abc', 10, '{}');
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', true);
select t.ok((select last_published_at is not null and content_changed_at is not null from public.catalog_status),
            'admin sees catalog_status');
reset role;
rollback;
