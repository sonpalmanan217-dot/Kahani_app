-- Minimal stand-in for what Supabase provides, so schema.sql can be tested on a
-- plain local Postgres. NOT for production.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin noinherit; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin noinherit bypassrls; end if;
end $$;

create schema if not exists auth;
create table if not exists auth.users (
  id            uuid primary key default gen_random_uuid(),
  email         varchar(255),
  phone         text,
  is_anonymous  boolean not null default false,
  email_confirmed_at timestamptz,
  last_sign_in_at timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz default now()
);
-- Sessions and rotating refresh tokens (column types as in Supabase Auth): a guest's
-- session refreshes while the app is used, without a new sign-in.
create table if not exists auth.sessions (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references auth.users(id) on delete cascade,
  created_at    timestamptz default now(),
  updated_at    timestamptz default now(),
  refreshed_at  timestamp without time zone,
  not_after     timestamptz
);
create table if not exists auth.refresh_tokens (
  id          bigserial primary key,
  token       varchar(255),
  user_id     varchar(255),
  revoked     boolean,
  created_at  timestamptz default now(),
  updated_at  timestamptz default now(),
  session_id  uuid references auth.sessions(id) on delete cascade
);

-- Linked sign-in providers (Google, Apple, phone); anonymous users have none.
create table if not exists auth.identities (
  id            uuid primary key default gen_random_uuid(),
  provider_id   text not null,
  user_id       uuid not null references auth.users(id) on delete cascade,
  provider      text not null,
  created_at    timestamptz default now(),
  updated_at    timestamptz default now()
);

-- Same lookup order as Supabase's auth.uid().
create or replace function auth.uid() returns uuid language sql stable as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')
  )::uuid
$$;

grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;
grant all on auth.users, auth.sessions, auth.refresh_tokens, auth.identities to service_role;

create schema if not exists storage;
create table if not exists storage.buckets (id text primary key, name text, public boolean default false);

-- Supabase grants everything in `public` to the API roles by default and relies on
-- row level security; do the same so the tests prove RLS (not missing grants) protects data.
grant usage on schema public to anon, authenticated, service_role;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
