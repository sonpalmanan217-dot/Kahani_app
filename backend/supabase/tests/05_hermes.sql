-- Agent credentials are owned by humans and never returned by a list/read.
begin;
select t.setup_users();
set local role anon;
select t.fails('select * from public.hermes_agents', 'anonymous cannot read hashes');
select t.fails('select * from public.admin_list_agents()', 'anonymous cannot list agents');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
select t.fails('select * from public.admin_list_agents()', 'editor cannot list agents', 'owners only');
select t.fails($$select public.admin_create_agent('writer',array['catalog.read'])$$, 'editor cannot issue keys', 'owners only');
select t.fails($$select public.admin_revoke_agent(gen_random_uuid())$$, 'editor cannot revoke keys', 'owners only');
select t.fails($$select public.hermes_authorize('fake','test')$$, 'cannot use hash lookup from browser');
select t.fails($$select public.hermes_set_premium(gen_random_uuid(),null)$$, 'gift RPC is server only');
select t.fails($$select public.hermes_add_editor(gen_random_uuid())$$, 'editor RPC is server only');
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select t.fails('select * from public.hermes_agents', 'owner cannot retrieve hashes');
select t.fails($$select public.admin_create_agent('bot',array['*'])$$, 'cannot grant wildcard');
select t.fails($$select public.admin_create_agent('  ',array['catalog.read'])$$, 'reject blank name');
select t.fails($$select public.admin_create_agent('bot',array[]::text[])$$, 'reject empty grants');
select t.fails($$select public.admin_create_agent('bot',array['catalog.read'],0)$$, 'reject zero duration');
select t.fails($$select public.admin_create_agent('bot',array['catalog.read'],366)$$, 'expiry is bounded');
select public.admin_create_agent('Stories',array['catalog.read','drafts.write'],30) as issued \gset
select :'issued'::jsonb->>'id' as aid, encode(sha256(convert_to(:'issued'::jsonb->>'key','UTF8')),'hex') as hash \gset
select t.ok(:'issued'::jsonb->>'key' ~ '^kh_[0-9a-f]{64}$', 'issued key format');
select t.ok((select count(*) = 1 and bool_and(not (to_jsonb(h) ?| array['key_hash','key'])) from public.admin_list_agents() h),
            'agent list has no credentials');
set local role service_role;
set local request.jwt.claim.sub = '';
select t.ok(public.hermes_authorize('wrong','list_genres') is null, 'bad token rejected');
select t.ok(public.hermes_authorize(:'hash','list_genres')->'scopes' ? 'drafts.write', 'lookup returns current scopes');
select t.ok((select last_action = 'list_genres' and last_used_at is not null from public.hermes_agents where id=:'aid'), 'usage recorded');
update public.hermes_agents set expires_at = now() where id=:'aid';
select t.ok(public.hermes_authorize(:'hash','list_genres') is null, 'expired token rejected');
update public.hermes_agents set expires_at = now()+interval '1 day' where id=:'aid';
update public.admins set role='editor' where user_id='00000000-0000-0000-0000-000000000001';
select t.ok(public.hermes_authorize(:'hash','list_genres') is null, 'owner demotion cuts access');
update public.admins set role='owner' where user_id='00000000-0000-0000-0000-000000000001';
select t.ok(public.admin_analytics(7) ? 'days', 'service can read aggregate report');
select t.ok((public.hermes_set_premium('00000000-0000-0000-0000-000000000003',now()+interval '3 days')).source='admin', 'grant gift');
select t.ok((public.hermes_set_premium('00000000-0000-0000-0000-000000000003',null)).premium_until <= now(), 'revoke gift');
update public.entitlements set source='revenuecat', premium_until=now()+interval '5 days' where user_id='00000000-0000-0000-0000-000000000003';
select t.fails($$select public.hermes_set_premium('00000000-0000-0000-0000-000000000003',null)$$, 'paid access cannot be revoked');
select t.fails($$select public.hermes_set_premium('00000000-0000-0000-0000-000000000003',now()+interval '1 day')$$, 'paid access cannot be overwritten');
-- A longer gift over a live subscription: the webhook still records the paid expiry.
update public.entitlements set source='admin', premium_until=now()+interval '30 days', store_until=now()+interval '5 days'
  where user_id='00000000-0000-0000-0000-000000000003';
select t.fails($$select public.hermes_set_premium('00000000-0000-0000-0000-000000000003',now()+interval '1 day')$$, 'gift cannot be cut below paid expiry');
select t.ok((public.hermes_set_premium('00000000-0000-0000-0000-000000000003',now()+interval '10 days')).source='admin', 'gift beyond paid expiry allowed');
select t.ok((select r.source='revenuecat' and r.premium_until > now()+interval '4 days'
               from public.hermes_set_premium('00000000-0000-0000-0000-000000000003',null) r), 'agent revoke keeps the paid subscription');
update public.entitlements set source='admin', premium_until=now()+interval '30 days', store_until=now()+interval '5 days'
  where user_id='00000000-0000-0000-0000-000000000003';
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select t.ok((select r.source='revenuecat' and r.premium_until > now()+interval '4 days'
               from public.admin_set_premium('00000000-0000-0000-0000-000000000003',null) r), 'dashboard revoke keeps the paid subscription');
select t.ok((select r.premium_until > now()+interval '4 days'
               from public.admin_set_premium('00000000-0000-0000-0000-000000000003',now()+interval '1 day') r), 'dashboard short gift keeps paid expiry');
select t.ok((select r.source='admin' and r.premium_until > now()+interval '19 days'
               from public.admin_set_premium('00000000-0000-0000-0000-000000000003',now()+interval '20 days') r), 'dashboard longer gift wins');
set local role service_role;
set local request.jwt.claim.sub = '';
update public.entitlements set store_until=now()-interval '1 day' where user_id='00000000-0000-0000-0000-000000000003';
select t.ok((public.hermes_set_premium('00000000-0000-0000-0000-000000000003',null)).premium_until <= now(), 'expired subscription: revoke ends access');
-- Editors: staff accounts only, never an app install.
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-000000000005', 'staff@example.com', now()),
  ('00000000-0000-0000-0000-000000000006', 'pending@example.com', null);
select t.fails($$select public.hermes_add_editor('00000000-0000-0000-0000-000000000004')$$, 'anonymous install cannot be editor', 'confirmed e-mail');
select t.fails($$select public.hermes_add_editor('00000000-0000-0000-0000-000000000003')$$, 'phone-only viewer cannot be editor', 'confirmed e-mail');
select t.fails($$select public.hermes_add_editor('00000000-0000-0000-0000-000000000006')$$, 'unconfirmed e-mail cannot be editor', 'confirmed e-mail');
select t.fails($$select public.hermes_add_editor(gen_random_uuid())$$, 'unknown user cannot be editor', 'confirmed e-mail');
select t.ok((public.hermes_add_editor('00000000-0000-0000-0000-000000000005')).role='editor', 'confirmed staff account added');
select t.fails($$select public.hermes_add_editor('00000000-0000-0000-0000-000000000005')$$, 'no duplicate editor', 'already an admin');
update auth.users set email_confirmed_at=now() where id='00000000-0000-0000-0000-000000000001';
select t.fails($$select public.hermes_add_editor('00000000-0000-0000-0000-000000000001')$$, 'owner role unchanged', 'already an admin');
select t.ok((select role='owner' from public.admins where user_id='00000000-0000-0000-0000-000000000001'), 'owner still owner');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select public.admin_revoke_agent(:'aid');
set local role service_role;
select t.ok(public.hermes_authorize(:'hash','list_genres') is null, 'revocation is effective on next call');
select t.ok(public.admin_reorder(array['legacy-ep-02','legacy-ep-01'],'legacy-series')=2, 'service can swap episodes');
select t.ok((select episode_number=1 from public.episodes where id='legacy-ep-02'), 'swap applied');
select t.ok(public.admin_review('episode',array['legacy-ep-01'],'rejected')=1,'agent review changes status');
select t.fails($$select public.admin_review('episode',array['legacy-ep-01','missing-id'],'published')$$,'missing review row aborts batch');
select t.ok((select status='rejected' from public.episodes where id='legacy-ep-01'), 'failed batch rolled back');
update public.episodes set video_url='',media_path=null where id='legacy-ep-01';
select t.fails($$select public.admin_review('episode',array['legacy-ep-01'],'published')$$,'no publishing without playback');
set local role authenticated;
select t.fails($$select public.admin_reorder(array['legacy-ep-01'],'legacy-series')$$, 'partial order rejected', 'list changed');
select t.fails($$select public.admin_reorder(array['legacy-ep-02','legacy-ep-02'],'legacy-series')$$, 'duplicate order rejected', 'list changed');
select t.ok(public.admin_reorder(array['legacy-ep-01','legacy-ep-02'],'legacy-series')=2, 'admin can reorder episodes');
select t.ok(public.admin_reorder(array(select id from public.genres order by id desc))=9, 'admin can reorder genres');
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';
select t.fails($$select public.admin_reorder(array(select id from public.genres))$$,'viewer cannot reorder','admins only');
select t.fails($$select public.admin_review('short',array['legacy-short'],'rejected')$$,'viewer cannot review','admins only');
rollback;
