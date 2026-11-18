-- ============================================================================
--  Account deletion — migration 0013
-- ============================================================================
--  Two families with a row in every table. Family A is deleted the way the
--  backend deletes it:
--
--    record_account_deletion_request → delete auth.users (what Supabase Auth's
--    admin API does) → purge_auth_traces → complete_account_deletion
--
--  Then every uuid column of every table, in public and in auth, is searched
--  for any of A's ids, and B's rows are counted again. Any failure raises.
--
--  Run via ./scripts/verify-sql.sh
-- ============================================================================

\set ON_ERROR_STOP on

-- ----------------------------------------------------------------------------
--  Fixtures
-- ----------------------------------------------------------------------------

create function pg_temp.make_family(p uuid, mail text)
returns void
language plpgsql
as $$
declare
    c1 uuid; c2 uuid; s uuid; w uuid; g uuid;
begin
    insert into auth.users (id, email, raw_user_meta_data)
        values (p, mail, '{"name":"أسرة الحذف"}');

    -- A subscription that grants credits, so the balance and ledger exist.
    perform public.apply_subscription_state(
        p, 'otid-' || p, 'tx-' || p, 'com.anees.family.monthly', 'active', 'production',
        now() - interval '2 days', now() - interval '2 days', now() + interval '28 days',
        p_app_account_token => p);

    insert into children (parent_id, name, age) values (p, 'الطفل الأول', 7) returning id into c1;
    insert into children (parent_id, name, age) values (p, 'الطفل الثاني', 9) returning id into c2;

    insert into writing_attempts (child_id, original_text, corrected_text, score)
        values (c1, 'ذهبت الى المدرسه', 'ذهبتُ إلى المدرسة', 80) returning id into w;
    insert into writing_errors (attempt_id, wrong, correct) values (w, 'المدرسه', 'المدرسة');
    insert into pronunciation_attempts (child_id, target_letter, score, is_correct) values (c1, 'ب', 90, true);
    insert into handwriting_attempts (child_id, target_letter, score) values (c2, 'ج', 70);
    insert into stories (child_id, content) values (c1, 'كان يا ما كان') returning id into s;
    insert into story_questions (story_id, question, correct_answer, wrong_answers)
        values (s, 'من بطل القصة؟', 'أنيس', array['قط', 'نمر', 'فيل']);
    insert into reading_attempts (child_id, story_id, score) values (c1, s, 85);
    insert into game_sessions (child_id) values (c2) returning id into g;
    insert into game_answers (session_id, word, question, correct_answer, is_correct)
        values (g, 'شمس', 'ما معنى شمس؟', 'نجم', true);
    insert into child_achievements (child_id, achievement_code)
        select c1, code from achievements limit 1;
    insert into daily_progress (child_id, day) values (c1, current_date)
        on conflict do nothing;
    insert into child_insights (child_id, payload, evidence_hash) values (c1, '{}', 'h');

    perform public.reserve_credits(p, c1, 'story_generation', 'key-' || p);
    perform public.consume_free_quota(p, c2, 'word_game_round', 'quota-' || p);
    insert into ai_usage_logs (parent_id, child_id, operation, outcome)
        values (p, c1, 'story_generation', 'success');
    insert into subscription_events (notification_uuid, notification_type, original_transaction_id, parent_id)
        values ('n-' || p, 'DID_RENEW', 'otid-' || p, p);

    perform public.deletion_password_failed(p);

    -- What Supabase Auth itself writes: a sign-in in its audit log, and a
    -- PKCE flow.
    insert into auth.audit_log_entries (payload, ip_address) values (json_build_object(
        'actor_id', p::text, 'actor_username', mail, 'action', 'login',
        'traits', json_build_object('provider', 'email')), '203.0.113.7');
    insert into auth.flow_state (user_id, auth_code) values (p, 'code');
end;
$$;

-- Every id that identifies something of the family.
create function pg_temp.family_ids(p uuid)
returns table (id uuid)
language sql
as $$
    select p
    union select c.id from children c where c.parent_id = p
    union select s.id from stories s join children c on c.id = s.child_id where c.parent_id = p
    union select w.id from writing_attempts w join children c on c.id = w.child_id where c.parent_id = p
    union select g.id from game_sessions g join children c on c.id = g.child_id where c.parent_id = p
    union select a.id from ai_credit_accounts a where a.parent_id = p
    union select s.id from subscriptions s where s.parent_id = p;
$$;

-- For each table and uuid column in public and auth, how many rows hold one
-- of the given ids.
create function pg_temp.rows_holding(ids uuid[])
returns table (tbl text, col text, n bigint)
language plpgsql
as $$
declare r record;
begin
    for r in
        select c.table_schema, c.table_name, c.column_name
          from information_schema.columns c
          join information_schema.tables t
            on t.table_schema = c.table_schema and t.table_name = c.table_name
         where c.table_schema in ('public', 'auth')
           and t.table_type = 'BASE TABLE'
           and c.data_type = 'uuid'
    loop
        tbl := r.table_schema || '.' || r.table_name;
        col := r.column_name;
        execute format('select count(*) from %I.%I where %I = any($1)',
                       r.table_schema, r.table_name, r.column_name)
           into n using ids;
        if n > 0 then return next; end if;
    end loop;
end;
$$;

select pg_temp.make_family('0d000000-0000-4000-8000-0000000000a1', 'deleted@anees.test');
select pg_temp.make_family('0d000000-0000-4000-8000-0000000000b2', 'kept@anees.test');

create temp table a_ids as select id from pg_temp.family_ids('0d000000-0000-4000-8000-0000000000a1');
create temp table b_before as
    select * from pg_temp.rows_holding(array(select id from pg_temp.family_ids('0d000000-0000-4000-8000-0000000000b2')));
grant select on a_ids, b_before to service_role, authenticated, anon;

do $$
begin
    assert (select count(*) from a_ids) >= 8, 'family A fixtures are incomplete';
    -- Every table the deletion has to reach really has a row of A's.
    assert (select count(distinct tbl) from pg_temp.rows_holding(array(select id from a_ids))) >= 17,
        'family A should have rows in every family table';
    raise notice 'pass  two families with a row in every table';
end $$;

-- ----------------------------------------------------------------------------
--  Nothing here is open to the app
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
set local request.jwt.claim.sub = '0d000000-0000-4000-8000-0000000000a1';
do $$
declare f text;
begin
    begin
        perform count(*) from account_deletions;
        raise exception 'FAIL: a parent can read account_deletions';
    exception when insufficient_privilege then null;
    end;
    begin
        perform count(*) from account_deletion_throttle;
        raise exception 'FAIL: a parent can read the deletion throttle';
    exception when insufficient_privilege then null;
    end;
    foreach f in array array[
        $s$select public.deletion_password_succeeded('0d000000-0000-4000-8000-0000000000a1')$s$,
        $s$select public.deletion_password_failed('0d000000-0000-4000-8000-0000000000b2')$s$,
        $s$select public.deletion_password_lock('0d000000-0000-4000-8000-0000000000a1')$s$,
        $s$select public.record_account_deletion_request('0d000000-0000-4000-8000-0000000000a1', false)$s$,
        $s$select public.complete_account_deletion('0d000000-0000-4000-8000-0000000000a1', true)$s$,
        $s$select public.account_was_deleted('0d000000-0000-4000-8000-0000000000a1')$s$,
        $s$select public.purge_auth_traces('0d000000-0000-4000-8000-0000000000a1', null)$s$
    ] loop
        begin
            execute f;
            raise exception 'FAIL: a parent ran %', f;
        exception when insufficient_privilege then null;
        end;
    end loop;
    raise notice 'pass  a parent reads neither table and runs none of the deletion functions';
end $$;
rollback;

begin;
set local role anon;
do $$
begin
    begin
        perform public.purge_auth_traces('0d000000-0000-4000-8000-0000000000a1', null);
        raise exception 'FAIL: anon ran purge_auth_traces';
    exception when insufficient_privilege then null;
    end;
    raise notice 'pass  anon runs none of them either';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  Wrong passwords
-- ----------------------------------------------------------------------------

begin;
set local role service_role;
do $$
declare
    a uuid := '0d000000-0000-4000-8000-0000000000a1';
    r jsonb;
begin
    -- make_family already recorded one failure.
    perform public.deletion_password_failed(a);
    perform public.deletion_password_failed(a);
    r := public.deletion_password_failed(a);
    assert (r ->> 'failures')::int = 4 and (r ->> 'remaining')::int = 1, r::text;
    assert public.deletion_password_lock(a) ->> 'locked_until' is null, 'locked too early';

    r := public.deletion_password_failed(a);
    assert (r ->> 'remaining')::int = 0 and r ->> 'locked_until' is not null, r::text;
    assert public.deletion_password_lock(a) ->> 'locked_until' is not null, 'not locked after 5';

    -- While locked, more attempts change nothing.
    r := public.deletion_password_failed(a);
    assert (r ->> 'remaining')::int = 0, r::text;

    -- The other family is not affected.
    assert public.deletion_password_lock('0d000000-0000-4000-8000-0000000000b2') ->> 'locked_until' is null;

    -- The right password clears the count.
    perform public.deletion_password_succeeded(a);
    assert public.deletion_password_lock(a) ->> 'locked_until' is null;
    r := public.deletion_password_failed(a);
    assert (r ->> 'failures')::int = 1, r::text;
    raise notice 'pass  5 wrong passwords lock deletion; the lock is per family; the right one clears it';
end $$;
rollback;

begin;
do $$
declare
    a uuid := '0d000000-0000-4000-8000-0000000000a1';
    r jsonb;
begin
    -- Failures older than the window start a new count.
    update account_deletion_throttle
       set failures = 4, window_started_at = now() - interval '16 minutes' where parent_id = a;
    r := public.deletion_password_failed(a);
    assert (r ->> 'failures')::int = 1, r::text;

    -- After a lock ends, the count starts again.
    update account_deletion_throttle
       set failures = 5, locked_until = now() - interval '1 minute' where parent_id = a;
    assert public.deletion_password_lock(a) ->> 'locked_until' is null, 'an ended lock still locks';
    r := public.deletion_password_failed(a);
    assert (r ->> 'failures')::int = 1 and r ->> 'locked_until' is null, r::text;

    -- The numbers are configuration.
    update billing_settings set int_value = 2 where key = 'deletion_password_max_failures';
    r := public.deletion_password_failed(a);
    assert r ->> 'locked_until' is not null, 'max_failures = 2 should lock on the second';
    raise notice 'pass  the failure window and the lock expire; the limit is a billing_settings row';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  Guards before the delete
-- ----------------------------------------------------------------------------

begin;
set local role service_role;
do $$
declare a uuid := '0d000000-0000-4000-8000-0000000000a1';
begin
    begin
        perform public.purge_auth_traces(a, 'deleted@anees.test');
        raise exception 'FAIL: auth traces purged while the user exists';
    exception when object_not_in_prerequisite_state then null;
    end;
    assert (public.complete_account_deletion(a, true) ->> 'completed')::boolean = false,
        'a deletion was marked complete while the parent exists';
    assert not public.account_was_deleted(a);
    raise notice 'pass  traces are not purged, nor the deletion marked complete, while the account exists';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  The deletion
-- ----------------------------------------------------------------------------

set role service_role;
select public.record_account_deletion_request('0d000000-0000-4000-8000-0000000000a1', true);
-- A retry before the delete went through.
select public.record_account_deletion_request('0d000000-0000-4000-8000-0000000000a1', false);
reset role;

-- What Supabase Auth's admin API does: one statement, one transaction.
delete from auth.users where id = '0d000000-0000-4000-8000-0000000000a1';
-- And the entry it then writes to its own audit log.
insert into auth.audit_log_entries (payload) values (json_build_object(
    'actor_id', '00000000-0000-0000-0000-000000000000', 'actor_username', 'service_role',
    'action', 'user_deleted', 'traits', json_build_object(
        'user_email', 'deleted@anees.test',
        'user_id', '0d000000-0000-4000-8000-0000000000a1')));

set role service_role;
do $$
declare
    a uuid := '0d000000-0000-4000-8000-0000000000a1';
    r jsonb;
begin
    r := public.purge_auth_traces(a, 'Deleted@Anees.test');
    assert (r ->> 'purged')::boolean, r::text;
    assert (r ->> 'audit_log_entries')::int = 2, r::text;
    assert (r ->> 'flow_state')::int = 1, r::text;

    r := public.complete_account_deletion(a, true);
    assert (r ->> 'completed')::boolean and (r ->> 'had_billing_subscription')::boolean, r::text;
    assert public.account_was_deleted(a);

    -- A retry after it finished changes nothing.
    r := public.purge_auth_traces(a, 'deleted@anees.test');
    assert (r ->> 'audit_log_entries')::int = 0, r::text;
    r := public.complete_account_deletion(a, null);
    assert (r ->> 'completed')::boolean, r::text;
end $$;
reset role;

do $$
declare
    a uuid := '0d000000-0000-4000-8000-0000000000a1';
    left_over text;
    d account_deletions;
begin
    select string_agg(tbl || '.' || col || ' (' || n || ')', ', ') into left_over
      from pg_temp.rows_holding(array(select id from a_ids))
     where tbl <> 'public.account_deletions';
    assert left_over is null, 'left after deletion: ' || left_over;

    assert not exists (
        select 1 from auth.audit_log_entries e
         where e.payload::text ilike '%deleted@anees.test%'
            or e.payload::text like '%' || a || '%'), 'the auth audit log still names the account';

    select * into d from account_deletions where parent_id = a;
    assert d.completed_at is not null and d.attempts = 2
       and d.had_billing_subscription and d.auth_traces_purged, 'the deletion record is wrong';
    assert (select count(*) from account_deletions) = 1;

    -- The Apple notification log keeps Apple's ids, with no account.
    assert exists (select 1 from subscription_events
                    where original_transaction_id = 'otid-' || a and parent_id is null);
    raise notice 'pass  nothing of the deleted family remains in any table, public or auth';
    raise notice 'pass  kept: one account_deletions row; the Apple notification, unlinked';
end $$;

do $$
declare changed text;
begin
    select string_agg(coalesce(b.tbl, a.tbl) || '.' || coalesce(b.col, a.col), ', ') into changed
      from b_before b
      full join pg_temp.rows_holding(array(select id from pg_temp.family_ids('0d000000-0000-4000-8000-0000000000b2'))) a
        on a.tbl = b.tbl and a.col = b.col
     where a.n is distinct from b.n;
    assert changed is null, 'the other family changed: ' || changed;
    assert exists (select 1 from auth.audit_log_entries where payload::text like '%kept@anees.test%'),
        'the other family''s audit entries were purged';
    assert exists (select 1 from auth.flow_state where user_id = '0d000000-0000-4000-8000-0000000000b2');
    raise notice 'pass  the other family is untouched, down to its auth audit entries';
end $$;

-- Nothing can bring the family back: every table needs the parents row, and
-- only a new sign-up creates one.
do $$
declare a uuid := '0d000000-0000-4000-8000-0000000000a1';
begin
    begin
        insert into children (parent_id, name, age) values (a, 'عودة', 7);
        raise exception 'FAIL: a child was created for a deleted account';
    exception when foreign_key_violation then null;
    end;
    begin
        perform public.ensure_credit_account(a);
        raise exception 'FAIL: a credit account was created for a deleted account';
    exception when foreign_key_violation then null;
    end;
    assert (public.deletion_password_failed(a) ->> 'failures')::int = 0;
    raise notice 'pass  a request still in flight cannot recreate anything of the account';
end $$;

\echo ''
\echo 'PASS — account deletion checks passed.'
