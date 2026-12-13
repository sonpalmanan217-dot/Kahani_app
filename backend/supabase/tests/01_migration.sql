-- v3 data survives the v4 upgrade (schema.sql was applied twice), seed loaded.
begin;

select t.ok((select title_en = 'Old Story' and views = 77 and exclusive = false from public.series where id = 'legacy-series'),
            'v3 series row kept, exclusive defaults to false');
select t.ok((select app_code = 'K901' and access = 'ad' and likes = 5 and video_url like 'https://cdn.example.com/%'
               and media_path is null and featured = false and instagram_part2 = false and views = 0
               from public.episodes where id = 'legacy-ep-01'),
            'v3 episode row kept, v4 columns defaulted');
select t.ok((select status = 'pending_review' from public.episodes where id = 'legacy-ep-02'), 'v3 pending row kept');
select t.ok((select count(*) = 1 from public.shorts where id = 'legacy-short'), 'v3 short kept');
select t.ok((select count(*) = 1 from public.profiles where id = '00000000-0000-0000-0000-0000000000a1'
               and phone = '919800000001'), 'pre-v4 user backfilled into profiles');

-- seed
select t.ok((select count(*) from public.genres) = 9, '9 genres');
select t.ok((select count(*) from public.genres where art like 'asset:%') = 9, 'genre art filled by seed');
select t.ok((select count(*) from public.series where id <> 'legacy-series') = 10, '10 demo series');
select t.ok((select count(*) from public.episodes where source = 'demo') = 48, '48 demo episodes');
select t.ok((select count(*) from public.shorts where source = 'demo') = 9, '9 demo shorts');
select t.ok((select count(*) from public.episodes where source = 'demo' and app_code is not null) = 4,
            'app codes kept, empty code -> null');
select t.ok((select count(*) from public.episodes where instagram_part2) >= 1, 'instagram_part2 rows present');
select t.ok((select count(*) from public.episodes where todays_pick_date = (now() at time zone 'Asia/Kolkata')::date) = 1,
            'one todays pick');
select t.ok((select count(*) from public.episodes where source = 'demo' and publish_at > now()) = 1,
            'one demo episode scheduled in the future (hidden until then)');
select t.ok((select bool_and(publish_at <= now() + interval '1 day') from public.episodes where source = 'demo'),
            'demo dates shifted to now');

-- constraints
select t.fails($$insert into public.episodes (id, series_id, episode_number, title, media_path)
                 values ('x-1', 'legacy-series', 9, 'x', 'https://evil/x.m3u8')$$, 'media_path format enforced');
select t.fails($$update public.episodes set todays_pick_date = (now() at time zone 'Asia/Kolkata')::date
                 where id = 'legacy-ep-01'$$, 'only one todays pick per date');
select t.fails($$insert into public.media_jobs (kind, target_id, incoming_key, status)
                 values ('episode', 'legacy-ep-01', 'incoming/a.mp4', 'weird')$$, 'media_jobs status checked');

-- re-running seed is harmless (rows exist -> left alone)
select t.ok((select count(*) from public.episodes) = 50, '48 demo and two legacy episodes after re-seeding');

-- counter-only updates keep updated_at; content edits bump it
set local session_replication_role = replica;            -- bypass triggers to plant an old timestamp
update public.episodes set updated_at = '2000-01-01' where id = 'legacy-ep-01';
set local session_replication_role = origin;
update public.episodes set likes = likes + 1, views = views + 1 where id = 'legacy-ep-01';
select t.ok((select updated_at = '2000-01-01' from public.episodes where id = 'legacy-ep-01'),
            'counter-only update keeps updated_at');
update public.episodes set title_en = 'First!' where id = 'legacy-ep-01';
select t.ok((select updated_at = now() from public.episodes where id = 'legacy-ep-01'),
            'content edit bumps updated_at');
select t.ok(public.content_changed('{"a":1,"likes":1}', '{"a":1,"likes":2}') = false
            and public.content_changed('{"a":1}', '{"a":2}'), 'content_changed() ignores counters');
rollback;
