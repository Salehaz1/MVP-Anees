-- ============================================================================
--  Anees — account deletion (App Store guideline 5.1.1(v))
-- ============================================================================
--  The backend deletes an account through Supabase Auth's admin API: the
--  auth.users row goes, and with it — in the same transaction — parents,
--  children, every activity table, subscriptions, the credit balance and its
--  ledger, AI usage logs and free-quota use (every one cascades from parents).
--
--  What this migration adds:
--
--  1. account_deletions — the one record kept after an account is deleted:
--     the deleted user's id, when, how many attempts, and whether an App Store
--     subscription was still billing. No name, email or child data. No foreign
--     key on purpose, so it outlives the account. Kept with no end date: it is
--     the proof the deletion happened, it makes a retried request safe, and a
--     later App Store notification carrying this id as appAccountToken is
--     recognised as "account deleted" instead of waiting to be linked.
--
--  2. account_deletion_throttle — wrong-password attempts at the deletion
--     step. Five wrong in 15 minutes lock deletion for 15 minutes (both are
--     rows in billing_settings). Cascades from parents, so nothing of it
--     outlives the account.
--
--  3. purge_auth_traces — deletes the user's entries from Supabase Auth's own
--     audit log (which holds the email and IP addresses, and gains a
--     "user_deleted" entry naming the email) and any PKCE flow state.
--     Best effort: on a hosted project the database owner may not be allowed
--     to write the auth schema, so each delete reports its own failure
--     instead of raising. See docs/subscriptions.md, "Before release".
--
--  Every table here is closed to the app; every function is executable by the
--  service role alone.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  Settings
-- ----------------------------------------------------------------------------

insert into public.billing_settings (key, int_value, description) values
    ('deletion_password_max_failures', 5,
     'Wrong passwords at the account-deletion step before deletion is locked.'),
    ('deletion_password_lock_minutes', 15,
     'How long account deletion stays locked, and the window the failures are counted in.')
on conflict (key) do nothing;

alter table public.billing_settings
    add constraint billing_settings_deletion_minimums check (
        (key <> 'deletion_password_max_failures' or int_value between 1 and 20)
        and (key <> 'deletion_password_lock_minutes' or int_value between 1 and 1440)
    );

-- ----------------------------------------------------------------------------
--  account_deletions
-- ----------------------------------------------------------------------------

create table public.account_deletions (
    -- auth.users.id of the deleted account. No foreign key: it outlives it.
    parent_id                 uuid        primary key,
    requested_at              timestamptz not null default now(),
    completed_at              timestamptz,
    attempts                  integer     not null default 1 check (attempts >= 1),
    -- An App Store subscription was active and set to renew when the parent
    -- confirmed: Apple keeps billing until they cancel it in the App Store.
    had_billing_subscription  boolean     not null default false,
    -- purge_auth_traces succeeded (null: not attempted yet).
    auth_traces_purged        boolean
);

alter table public.account_deletions enable row level security;
revoke all on public.account_deletions from public, anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
--  account_deletion_throttle
-- ----------------------------------------------------------------------------

create table public.account_deletion_throttle (
    parent_id          uuid        primary key references public.parents (id) on delete cascade,
    failures           integer     not null default 0 check (failures >= 0),
    window_started_at  timestamptz not null default now(),
    locked_until       timestamptz
);

alter table public.account_deletion_throttle enable row level security;
revoke all on public.account_deletion_throttle from public, anon, authenticated, service_role;

-- ----------------------------------------------------------------------------
--  Functions
-- ----------------------------------------------------------------------------

create or replace function public.deletion_password_settings(out max_failures integer, out lock_minutes integer)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select
        coalesce((select int_value from public.billing_settings where key = 'deletion_password_max_failures'), 5),
        coalesce((select int_value from public.billing_settings where key = 'deletion_password_lock_minutes'), 15);
$$;

-- {locked_until} — null when the parent may try a password now.
create or replace function public.deletion_password_lock(p_parent uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select jsonb_build_object('locked_until', (
        select t.locked_until from public.account_deletion_throttle t
         where t.parent_id = p_parent and t.locked_until > now()));
$$;

-- One wrong password. Returns {failures, remaining, locked_until}.
-- Locked: the counter starts again once the lock ends.
create or replace function public.deletion_password_failed(p_parent uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_max     integer;
    v_minutes integer;
    v_row     public.account_deletion_throttle;
begin
    if not exists (select 1 from public.parents where id = p_parent) then
        return jsonb_build_object('failures', 0, 'remaining', 0, 'locked_until', null);
    end if;
    select max_failures, lock_minutes into v_max, v_minutes from public.deletion_password_settings();

    insert into public.account_deletion_throttle (parent_id) values (p_parent)
        on conflict (parent_id) do nothing;
    select * into v_row from public.account_deletion_throttle where parent_id = p_parent for update;

    if v_row.locked_until is not null and v_row.locked_until > now() then
        return jsonb_build_object('failures', v_max, 'remaining', 0, 'locked_until', v_row.locked_until);
    end if;

    -- A new window when the last one (or the last lock) is over.
    if v_row.window_started_at < now() - make_interval(mins => v_minutes)
       or v_row.locked_until is not null then
        v_row.failures := 0;
        v_row.window_started_at := now();
        v_row.locked_until := null;
    end if;

    v_row.failures := v_row.failures + 1;
    if v_row.failures >= v_max then
        v_row.locked_until := now() + make_interval(mins => v_minutes);
    end if;

    update public.account_deletion_throttle
       set failures = v_row.failures,
           window_started_at = v_row.window_started_at,
           locked_until = v_row.locked_until
     where parent_id = p_parent;

    return jsonb_build_object(
        'failures', v_row.failures,
        'remaining', greatest(v_max - v_row.failures, 0),
        'locked_until', v_row.locked_until);
end;
$$;

create or replace function public.deletion_password_succeeded(p_parent uuid)
returns void
language sql
security definer
set search_path = public, pg_temp
as $$
    delete from public.account_deletion_throttle where parent_id = p_parent;
$$;

-- Called once the password is confirmed, before the auth user is deleted.
-- A retry adds an attempt and keeps the first request time; whether a
-- subscription was billing stays true once it has been true.
create or replace function public.record_account_deletion_request(p_parent uuid, p_had_billing boolean)
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $$
    insert into public.account_deletions as d (parent_id, had_billing_subscription)
    values (p_parent, coalesce(p_had_billing, false))
    on conflict (parent_id) do update
        set attempts = d.attempts + 1,
            had_billing_subscription = d.had_billing_subscription or excluded.had_billing_subscription
    returning jsonb_build_object('attempts', attempts, 'completed', completed_at is not null);
$$;

-- Marks the deletion finished — only if nothing of the family is left.
-- Returns {completed, had_billing_subscription}.
create or replace function public.complete_account_deletion(p_parent uuid, p_auth_traces_purged boolean)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_row public.account_deletions;
begin
    if exists (select 1 from public.parents where id = p_parent) then
        return jsonb_build_object('completed', false, 'had_billing_subscription', null);
    end if;
    insert into public.account_deletions as d (parent_id, completed_at, auth_traces_purged)
    values (p_parent, now(), p_auth_traces_purged)
    on conflict (parent_id) do update
        set completed_at = coalesce(d.completed_at, now()),
            auth_traces_purged = coalesce(excluded.auth_traces_purged, d.auth_traces_purged)
    returning * into v_row;
    return jsonb_build_object('completed', true,
                              'had_billing_subscription', v_row.had_billing_subscription);
end;
$$;

create or replace function public.account_was_deleted(p_parent uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (select 1 from public.account_deletions
                    where parent_id = p_parent and completed_at is not null);
$$;

-- Supabase Auth's own traces of a deleted user. Refuses while the user exists.
create or replace function public.purge_auth_traces(p_user uuid, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_audit  integer := 0;
    v_flow   integer := 0;
    v_errors text[]  := '{}';
    v_email  text    := lower(nullif(btrim(p_email), ''));
begin
    if exists (select 1 from auth.users where id = p_user) then
        raise exception 'the user still exists' using errcode = '55000';
    end if;

    begin
        delete from auth.audit_log_entries e
         where e.payload ->> 'actor_id' = p_user::text
            or e.payload -> 'traits' ->> 'user_id' = p_user::text
            or (v_email is not null and (
                   lower(e.payload ->> 'actor_username') = v_email
                or lower(e.payload -> 'traits' ->> 'user_email') = v_email));
        get diagnostics v_audit = row_count;
    exception when others then
        v_errors := v_errors || ('audit_log_entries: ' || sqlstate);
    end;

    begin
        delete from auth.flow_state where user_id = p_user;
        get diagnostics v_flow = row_count;
    exception when others then
        v_errors := v_errors || ('flow_state: ' || sqlstate);
    end;

    return jsonb_build_object(
        'audit_log_entries', v_audit,
        'flow_state', v_flow,
        'purged', cardinality(v_errors) = 0,
        'errors', to_jsonb(v_errors));
end;
$$;

-- ----------------------------------------------------------------------------
--  Grants: the service role alone
-- ----------------------------------------------------------------------------

do $$
declare f text;
begin
    foreach f in array array[
        'public.deletion_password_settings()',
        'public.deletion_password_lock(uuid)',
        'public.deletion_password_failed(uuid)',
        'public.deletion_password_succeeded(uuid)',
        'public.record_account_deletion_request(uuid, boolean)',
        'public.complete_account_deletion(uuid, boolean)',
        'public.account_was_deleted(uuid)',
        'public.purge_auth_traces(uuid, text)'
    ] loop
        execute format('revoke all on function %s from public, anon, authenticated', f);
        execute format('grant execute on function %s to service_role', f);
    end loop;
end $$;
