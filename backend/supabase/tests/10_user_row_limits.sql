-- User-writable rows are bounded: id format, profile field sizes, rows per user.
begin;
select t.setup_users();
set local role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000004', true);

-- What the app writes (catalog ids, upserts) still works.
insert into public.user_progress (user_id, episode_id, position_sec)
values ('00000000-0000-0000-0000-000000000004', 'mahabharat-untold-09', 12),
       ('00000000-0000-0000-0000-000000000004', 'sh_Short-1', 3);
insert into public.user_progress (user_id, episode_id, position_sec, completed)
values ('00000000-0000-0000-0000-000000000004', 'mahabharat-untold-09', 0, true)
on conflict (user_id, episode_id) do update set completed = excluded.completed, position_sec = excluded.position_sec;
select t.ok((select completed from public.user_progress where episode_id = 'mahabharat-untold-09'), 'progress upsert works');
insert into public.user_list (user_id, series_id) values ('00000000-0000-0000-0000-000000000004', 'mahabharat-untold')
on conflict do nothing;
select t.ok((select count(*) from public.user_list) = 1, 'my list insert works');

select t.fails($$insert into public.user_progress (user_id, episode_id) values
  ('00000000-0000-0000-0000-000000000004', repeat('x', 121))$$, 'progress id longer than 120 refused', 'user_progress_episode_id_fmt');
select t.fails($$insert into public.user_progress (user_id, episode_id) values
  ('00000000-0000-0000-0000-000000000004', 'a b')$$, 'progress id with a space refused', 'user_progress_episode_id_fmt');
select t.fails($$insert into public.user_list (user_id, series_id) values
  ('00000000-0000-0000-0000-000000000004', '')$$, 'empty series id refused', 'user_list_series_id_fmt');
select t.fails($$update public.profiles set display_name = repeat('n', 101)$$, 'display name over 100 refused', 'profiles_display_name_len');
select t.fails($$update public.profiles set language = repeat('l', 11)$$, 'language over 10 refused', 'profiles_language_len');
select t.fails($$update public.profiles set interests = array(select 'g' || i from generate_series(1, 31) i)$$,
               'more than 30 interests refused', 'profiles_interests_cap');
update public.profiles set display_name = 'Asha', language = 'en', interests = '{mythology,horror}';
select t.ok((select display_name = 'Asha' from public.profiles), 'normal profile update works');

-- Row caps (5000 progress rows, 1000 list rows per user).
insert into public.user_list (user_id, series_id)
select '00000000-0000-0000-0000-000000000004', 's' || i from generate_series(2, 1000) i;
select t.ok((select count(*) from public.user_list) = 1000, '1000 list rows allowed');
select t.fails($$insert into public.user_list (user_id, series_id) values
  ('00000000-0000-0000-0000-000000000004', 'one-more')$$, 'list row 1001 refused', 'row limit reached');
insert into public.user_progress (user_id, episode_id)
select '00000000-0000-0000-0000-000000000004', 'e' || i from generate_series(3, 5000) i;
select t.ok((select count(*) from public.user_progress) = 5000, '5000 progress rows allowed');
select t.fails($$insert into public.user_progress (user_id, episode_id) values
  ('00000000-0000-0000-0000-000000000004', 'one-more')$$, 'progress row 5001 refused', 'row limit reached');
select t.ok(t.rows($$update public.user_progress set position_sec = 9 where episode_id = 'e3'$$) = 1,
            'updates still work at the cap');
insert into public.user_progress (user_id, episode_id, position_sec)
values ('00000000-0000-0000-0000-000000000004', 'e4', 77)
on conflict (user_id, episode_id) do update set position_sec = excluded.position_sec;
select t.ok((select position_sec = 77 from public.user_progress where episode_id = 'e4'),
            'the app''s upsert of an existing row works at the cap');
insert into public.user_list (user_id, series_id) values ('00000000-0000-0000-0000-000000000004', 's5')
on conflict do nothing;
select t.ok((select count(*) from public.user_list) = 1000, 'ignore-duplicates list insert works at the cap');

-- Another user is not affected by this user's rows.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', true);
insert into public.user_list (user_id, series_id) values ('00000000-0000-0000-0000-000000000003', 'mahabharat-untold');
select t.ok((select count(*) from public.user_list) = 1, 'cap is per user');

select t.fails($$select public.cap_user_rows()$$, 'cap_user_rows is not callable by users');
rollback;
