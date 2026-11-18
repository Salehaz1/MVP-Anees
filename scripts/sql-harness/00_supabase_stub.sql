-- Minimal stand-in for the parts of a Supabase database the Anees migrations
-- touch. Local verification only — never applied to a real project, which
-- already provides all of this.
--
-- Covers: the auth schema and users table, auth.uid(), and the anon /
-- authenticated / service_role roles.

create schema if not exists auth;

create table if not exists auth.users (
    id                  uuid primary key default gen_random_uuid(),
    email               text,
    raw_user_meta_data  jsonb default '{}'::jsonb,
    created_at          timestamptz not null default now()
);

-- Supabase Auth's own audit log and PKCE flow state, as the real auth schema
-- shapes them: no foreign key to users, so they outlive a deleted user unless
-- purge_auth_traces (migration 0013) removes them.
create table if not exists auth.audit_log_entries (
    instance_id  uuid,
    id           uuid primary key default gen_random_uuid(),
    payload      json,
    created_at   timestamptz default now(),
    ip_address   varchar(64) not null default ''
);

create table if not exists auth.flow_state (
    id          uuid primary key default gen_random_uuid(),
    user_id     uuid,
    auth_code   text,
    created_at  timestamptz default now()
);

-- Supabase derives this from the request JWT. Locally it reads a session GUC so
-- tests can act as a specific parent: set local request.jwt.claim.sub = '<uuid>'
create or replace function auth.uid()
returns uuid
language sql
stable
as $$
    select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;

do $$
begin
    if not exists (select 1 from pg_roles where rolname = 'anon') then
        create role anon nologin;
    end if;
    if not exists (select 1 from pg_roles where rolname = 'authenticated') then
        create role authenticated nologin;
    end if;
    if not exists (select 1 from pg_roles where rolname = 'service_role') then
        create role service_role nologin bypassrls;
    end if;
end
$$;

grant usage on schema public to anon, authenticated, service_role;

-- What a Supabase project does to every table, sequence and function created
-- in public: all three API roles get everything, and access is narrowed by
-- revoking. Mirrored here so the tests prove the migrations' own revokes and
-- grants, not the stub's omissions.
alter default privileges in schema public grant all on tables    to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
