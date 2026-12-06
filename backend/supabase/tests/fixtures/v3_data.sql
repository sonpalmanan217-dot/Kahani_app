-- Data written with the v3 schema; must survive the v4 upgrade untouched.
insert into public.series (id, genre, title, title_en, views)
values ('legacy-series', 'history', 'पुरानी कहानी', 'Old Story', 77);
insert into public.episodes (id, series_id, episode_number, title, title_en, app_code, access,
                             likes, video_url, duration_sec, publish_at, status)
values ('legacy-ep-01', 'legacy-series', 1, 'पहला', 'First', 'K901', 'ad', 5,
        'https://cdn.example.com/legacy.mp4', 90, now() - interval '2 days', 'published'),
       ('legacy-ep-02', 'legacy-series', 2, 'दूसरा', 'Second', null, 'free', 0,
        'https://cdn.example.com/legacy2.mp4', 80, now() - interval '1 day', 'pending_review');
insert into public.shorts (id, series_id, episode_id, title, video_url, status)
values ('legacy-short', 'legacy-series', 'legacy-ep-01', 'झलक', 'https://cdn.example.com/s.mp4', 'published');
-- A user who signed up before v4 (no profile yet).
insert into auth.users (id, email, phone) values ('00000000-0000-0000-0000-0000000000a1', 'old@example.com', '919800000001');
