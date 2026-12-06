-- Tiny assertion helpers for the SQL tests (loaded by run_sql_tests.sh).
create schema if not exists t;
grant usage on schema t to public;

create or replace function t.ok(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is distinct from true then raise exception 'FAIL: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;

-- Passes when the statement raises (any error, or one whose message contains p_like).
create or replace function t.fails(p_sql text, msg text, p_like text default null) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if p_like is not null and position(p_like in sqlerrm) = 0 then
      raise exception 'FAIL: % (wrong error: %)', msg, sqlerrm;
    end if;
    raise notice 'ok - % (%)', msg, sqlerrm;
    return;
  end;
  raise exception 'FAIL: % (statement succeeded)', msg;
end $$;

-- Number of rows a statement touched (for UPDATE/DELETE that RLS silently filters).
create or replace function t.rows(p_sql text) returns bigint language plpgsql as $$
declare n bigint;
begin
  execute p_sql;
  get diagnostics n = row_count;
  return n;
end $$;

-- Test users: owner, editor, two viewers.
create or replace function t.setup_users() returns void language sql as $$
  insert into auth.users (id, email, phone, is_anonymous) values
    ('00000000-0000-0000-0000-000000000001', 'owner@example.com',  null, false),
    ('00000000-0000-0000-0000-000000000002', 'editor@example.com', null, false),
    ('00000000-0000-0000-0000-000000000003', null, '919811112222', false),
    ('00000000-0000-0000-0000-000000000004', null, null, true)
  on conflict do nothing;
  insert into public.admins (user_id, role) values
    ('00000000-0000-0000-0000-000000000001', 'owner'),
    ('00000000-0000-0000-0000-000000000002', 'editor')
  on conflict do nothing;
$$;

grant execute on all functions in schema t to public;
