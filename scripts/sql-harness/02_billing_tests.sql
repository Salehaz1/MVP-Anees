-- ============================================================================
--  Subscriptions, credits and active children — migrations 0007–0009
-- ============================================================================
--  Runs after 01_rls_tests.sql on the same throwaway database, with its own
--  fixtures. Any failure raises and aborts. Concurrency is checked separately
--  by 03_concurrency.sh, which needs two sessions.
--
--  Run via ./scripts/verify-sql.sh
-- ============================================================================

\set ON_ERROR_STOP on

-- ----------------------------------------------------------------------------
--  Fixtures
-- ----------------------------------------------------------------------------
--  0f..01 F1  free family
--  0f..02 PL  Plus, monthly
--  0f..03 FA  Family, monthly
--  0f..04 LO  only a local Plus row
--  0f..05 TR  Plus, in the free trial
--  0f..06 AN  Plus, annual
--  0f..07 UP  Plus → Family upgrade, then a refund
--  0f..08 OT  another account, tries to restore PL's subscription
--  0f..0a GR  billing grace period
--  0f..09 CC  used by 03_concurrency.sh

insert into auth.users (id, email, raw_user_meta_data) values
    ('0f000000-0000-4000-8000-000000000001', 'f1@anees.test', '{"name":"أسرة مجانية"}'),
    ('0f000000-0000-4000-8000-000000000002', 'pl@anees.test', '{"name":"أسرة بلس"}'),
    ('0f000000-0000-4000-8000-000000000003', 'fa@anees.test', '{"name":"أسرة العائلة"}'),
    ('0f000000-0000-4000-8000-000000000004', 'lo@anees.test', '{"name":"أسرة محلية"}'),
    ('0f000000-0000-4000-8000-000000000005', 'tr@anees.test', '{"name":"أسرة تجربة"}'),
    ('0f000000-0000-4000-8000-000000000006', 'an@anees.test', '{"name":"أسرة سنوية"}'),
    ('0f000000-0000-4000-8000-000000000007', 'up@anees.test', '{"name":"أسرة ترقية"}'),
    ('0f000000-0000-4000-8000-000000000008', 'ot@anees.test', '{"name":"حساب آخر"}'),
    ('0f000000-0000-4000-8000-000000000009', 'cc@anees.test', '{"name":"أسرة التزامن"}'),
    ('0f000000-0000-4000-8000-00000000000a', 'gr@anees.test', '{"name":"أسرة المهلة"}');

-- Applies a subscription the way the backend will: through
-- apply_subscription_state, as the service role.
create function pg_temp.subscribe(
    parent   uuid,
    original text,
    product  text,
    env      text        default 'production',
    anchor   timestamptz default now() - interval '1 day',
    expires  timestamptz default null,
    trial    boolean     default false,
    state    text        default 'active',
    grace    timestamptz default null
)
returns jsonb
language sql
as $$
    select public.apply_subscription_state(
        parent, original, original || ':' || to_char(anchor, 'YYYYMMDDHH24MISSUS'), product,
        state, env, anchor, anchor, coalesce(expires, anchor + interval '1 month'), grace, trial);
$$;

-- Adds a child as the database owner with a fixed age, so "oldest" is certain.
create function pg_temp.child(child_id uuid, parent uuid, child_name text, minutes_ago int)
returns void
language sql
as $$
    insert into public.children (id, parent_id, name, age, created_at)
    values (child_id, parent, child_name, 8, now() - make_interval(mins => minutes_ago));
$$;

create function pg_temp.paused(child_id uuid) returns boolean
language sql as $$ select paused_at is not null from public.children where id = child_id; $$;

create function pg_temp.balance(parent uuid) returns integer
language sql as $$ select balance from public.ai_credit_accounts where parent_id = parent; $$;

-- ----------------------------------------------------------------------------
--  Configuration is seeded with the decided values
-- ----------------------------------------------------------------------------

do $$
declare n int;
begin
    assert (select array_agg(max_active_children order by rank) from plan_limits) = array[1, 2, 4],
        'max_active_children should be 1 / 2 / 4';
    assert (select array_agg(monthly_credits order by rank) from plan_limits) = array[0, 400, 800],
        'monthly credits should be 0 / 400 / 800';
    assert (select array_agg(trial_credits order by rank) from plan_limits) = array[0, 80, 160],
        'trial credits should be 0 / 80 / 160';
    assert (select bool_and(active_switch_days = 30 and rollover_max_credits = 0) from plan_limits),
        'switch days should be 30 and rollover none';

    select count(*) into n from plan_products;
    assert n = 4, format('expected 4 products, saw %s', n);
    assert (select plan || '/' || period from plan_products where product_id = 'com.anees.family.annual')
        = 'family/annual', 'family annual maps wrongly';

    assert (select jsonb_object_agg(operation, cost) from credit_costs) = jsonb_build_object(
        'story_generation', 10, 'reading_passage', 5, 'story_questions', 2,
        'pronunciation_analysis', 2, 'writing_correction', 2, 'handwriting_evaluation', 3,
        'word_game_round', 0, 'dashboard_summary', 0), 'credit costs differ from the decision';

    assert (select array_agg(feature order by feature) from feature_configurations
             where plan = 'free' and enabled) = array['reading_companion', 'word_game'],
        'free should include only reading_companion and word_game';
    assert (select bool_and(enabled) from feature_configurations where plan in ('plus', 'family')),
        'plus and family should include every feature';

    assert not local_subscriptions_accepted(), 'accept_local_subscriptions must ship false';

    raise notice 'pass  configuration holds the decided limits, credits, costs and features';
end $$;

-- ----------------------------------------------------------------------------
--  Child limits 1 / 2 / 4, read from plan_limits
-- ----------------------------------------------------------------------------

select pg_temp.subscribe('0f000000-0000-4000-8000-000000000002', 'pl-orig', 'com.anees.plus.monthly');
select pg_temp.subscribe('0f000000-0000-4000-8000-000000000003', 'fa-orig', 'com.anees.family.monthly');

select pg_temp.child('c0000000-0001-4000-8000-000000000001', '0f000000-0000-4000-8000-000000000001', 'سلمى', 50);
select pg_temp.child('c0000000-0001-4000-8000-000000000002', '0f000000-0000-4000-8000-000000000001', 'نورة', 40);

select pg_temp.child('c0000000-0002-4000-8000-000000000001', '0f000000-0000-4000-8000-000000000002', 'خالد', 50);
select pg_temp.child('c0000000-0002-4000-8000-000000000002', '0f000000-0000-4000-8000-000000000002', 'مريم', 40);
select pg_temp.child('c0000000-0002-4000-8000-000000000003', '0f000000-0000-4000-8000-000000000002', 'عمر', 30);

select pg_temp.child('c0000000-0003-4000-8000-000000000001', '0f000000-0000-4000-8000-000000000003', 'ريم', 50);
select pg_temp.child('c0000000-0003-4000-8000-000000000002', '0f000000-0000-4000-8000-000000000003', 'سعد', 40);
select pg_temp.child('c0000000-0003-4000-8000-000000000003', '0f000000-0000-4000-8000-000000000003', 'هند', 30);
select pg_temp.child('c0000000-0003-4000-8000-000000000004', '0f000000-0000-4000-8000-000000000003', 'فهد', 20);
select pg_temp.child('c0000000-0003-4000-8000-000000000005', '0f000000-0000-4000-8000-000000000003', 'دانة', 10);

do $$
declare n int;
begin
    select count(*) into n from children
     where parent_id = '0f000000-0000-4000-8000-000000000001' and paused_at is null;
    assert n = 1, format('free: expected 1 active child, saw %s', n);

    select count(*) into n from children
     where parent_id = '0f000000-0000-4000-8000-000000000002' and paused_at is null;
    assert n = 2, format('plus: expected 2 active children, saw %s', n);

    select count(*) into n from children
     where parent_id = '0f000000-0000-4000-8000-000000000003' and paused_at is null;
    assert n = 4, format('family: expected 4 active children, saw %s', n);

    assert pg_temp.paused('c0000000-0001-4000-8000-000000000002'), 'free: the second child should be paused';
    assert pg_temp.paused('c0000000-0002-4000-8000-000000000003'), 'plus: the third child should be paused';
    assert pg_temp.paused('c0000000-0003-4000-8000-000000000005'), 'family: the fifth child should be paused';
    assert (select paused_reason from children where id = 'c0000000-0003-4000-8000-000000000005')
        = 'limit_reached', 'a child created at the limit should say why';

    raise notice 'pass  active children are limited to 1 / 2 / 4; extra children are created paused';
end $$;

-- The app's own insert path: a signed-in parent at the limit gets a paused
-- child, not an error.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '0f000000-0000-4000-8000-000000000002', true);
do $$
declare v_paused timestamptz; v_reason text;
begin
    insert into children (parent_id, name, age, avatar, level)
    values ('0f000000-0000-4000-8000-000000000002', 'ليلى', 6, 'owl', 'beginner')
    returning paused_at, paused_reason into v_paused, v_reason;
    assert v_paused is not null and v_reason = 'limit_reached',
        'a child the app adds at the limit should be created paused';
    raise notice 'pass  a child added by the app at the limit is created paused';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  Changing plan_limits changes the limit, with no code change
-- ----------------------------------------------------------------------------

do $$
declare
    v_parent uuid := '0f000000-0000-4000-8000-000000000001';
    v_extra  uuid := 'c0000000-0001-4000-8000-0000000000ff';
begin
    update plan_limits set max_active_children = 2 where plan = 'free';
    perform pg_temp.child(v_extra, v_parent, 'إضافي', 5);
    assert not pg_temp.paused(v_extra), 'with a free limit of 2, a second active child should fit';

    -- Back to 1. Stored state lags until reconciled, but child_is_active
    -- already refuses the newer child.
    update plan_limits set max_active_children = 1 where plan = 'free';
    assert child_is_active('c0000000-0001-4000-8000-000000000001'), 'the oldest child stays active';
    assert not child_is_active(v_extra), 'the newer child is over the limit at once';

    perform reconcile_active_children(v_parent);
    assert pg_temp.paused(v_extra), 'reconcile should pause the child over the limit';
    assert (select paused_reason from children where id = v_extra) = 'plan_change';

    delete from children where id = v_extra;
    raise notice 'pass  editing plan_limits changes the child limit immediately';
end $$;

-- ----------------------------------------------------------------------------
--  Activating a child past the limit is refused by the database
-- ----------------------------------------------------------------------------

do $$
begin
    begin
        update children set paused_at = null, paused_reason = null
         where id = 'c0000000-0001-4000-8000-000000000002';
        raise exception 'FAIL: a paused child was activated past the limit';
    exception when raise_exception then
        assert sqlerrm = 'child_limit_reached', format('unexpected error: %s', sqlerrm);
    end;
    raise notice 'pass  activating a child past the limit raises child_limit_reached';
end $$;

-- ----------------------------------------------------------------------------
--  children: column-level grants
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '0f000000-0000-4000-8000-000000000001', true);
do $$
declare
    stmt text;
    n int;
begin
    foreach stmt in array array[
        $s$update children set points = 999999 where id = 'c0000000-0001-4000-8000-000000000001'$s$,
        $s$update children set streak_days = 99 where id = 'c0000000-0001-4000-8000-000000000001'$s$,
        $s$update children set level_progress = 1 where id = 'c0000000-0001-4000-8000-000000000001'$s$,
        $s$update children set paused_at = null where id = 'c0000000-0001-4000-8000-000000000002'$s$,
        $s$update children set paused_reason = null where id = 'c0000000-0001-4000-8000-000000000002'$s$,
        $s$update children set active_changed_at = now() - interval '1 year' where id = 'c0000000-0001-4000-8000-000000000001'$s$,
        $s$update children set last_active_on = current_date where id = 'c0000000-0001-4000-8000-000000000001'$s$,
        $s$insert into children (parent_id, name, age, points) values ('0f000000-0000-4000-8000-000000000001', 'غش', 7, 500)$s$,
        $s$insert into children (parent_id, name, age, paused_at) values ('0f000000-0000-4000-8000-000000000001', 'غش', 7, null)$s$,
        $s$delete from children where id = 'c0000000-0001-4000-8000-000000000002'$s$,
        $s$truncate children$s$
    ]
    loop
        begin
            execute stmt;
            raise exception 'FAIL: the app could run: %', stmt;
        exception when insufficient_privilege then
            null;
        end;
    end loop;

    update children set name = 'سلمى أحمد', age = 9, avatar = 'cat', level = 'intermediate'
     where id = 'c0000000-0001-4000-8000-000000000001';
    get diagnostics n = row_count;
    assert n = 1, 'the app should still be able to edit name, age, avatar and level';

    raise notice 'pass  the app can edit a child''s profile but not points, streak, progress or paused state';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  RLS: each family reads only its own billing rows
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '0f000000-0000-4000-8000-000000000002', true);
do $$
declare n int;
begin
    select count(*) into n from subscriptions;
    assert n = 1, format('subscriptions: expected own 1, saw %s', n);
    assert (select original_transaction_id from subscriptions) = 'pl-orig';

    select count(*) into n from ai_credit_accounts;
    assert n = 1, format('credit accounts: expected own 1, saw %s', n);

    select count(*) into n from ai_credit_ledger
     where parent_id <> '0f000000-0000-4000-8000-000000000002';
    assert n = 0, 'another family''s ledger rows are visible';
    select count(*) into n from ai_credit_ledger;
    assert n >= 1, 'own ledger rows should be visible';

    select count(*) into n from plan_limits;
    assert n = 3, 'configuration should be readable when signed in';

    begin
        perform count(*) from subscription_events;
        raise exception 'FAIL: subscription_events is readable by a parent';
    exception when insufficient_privilege then null;
    end;
    begin
        perform count(*) from ai_usage_logs;
        raise exception 'FAIL: ai_usage_logs is readable by a parent';
    exception when insufficient_privilege then null;
    end;

    raise notice 'pass  a family reads its own subscription, balance and ledger, and no one else''s';
end $$;
commit;

begin;
set local role anon;
do $$
declare t text;
begin
    foreach t in array array['plan_limits', 'plan_products', 'credit_costs', 'plan_quotas',
                             'feature_configurations', 'subscriptions', 'subscription_events',
                             'ai_credit_accounts', 'ai_credit_ledger', 'ai_usage_logs', 'free_quota_usage']
    loop
        begin
            execute format('select count(*) from %I', t);
            raise exception 'FAIL: anon can read %', t;
        exception when insufficient_privilege then null;
        end;
    end loop;
    raise notice 'pass  anon reads none of the new tables';
end $$;
commit;

-- ----------------------------------------------------------------------------
--  No client writes, no client function calls
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '0f000000-0000-4000-8000-000000000002', true);
do $$
declare stmt text;
begin
    foreach stmt in array array[
        $s$update plan_limits set max_active_children = 99$s$,
        $s$insert into plan_products values ('x', 'plus', 'monthly')$s$,
        $s$update credit_costs set cost = 0$s$,
        $s$delete from plan_quotas$s$,
        $s$update feature_configurations set enabled = true$s$,
        $s$insert into subscriptions (parent_id, original_transaction_id, product_id, plan, period, status, environment, original_purchase_at, period_anchor_at, expires_at) values ('0f000000-0000-4000-8000-000000000002', 'forged', 'com.anees.family.annual', 'family', 'annual', 'active', 'production', now(), now(), now() + interval '1 year')$s$,
        $s$update subscriptions set expires_at = now() + interval '10 years'$s$,
        $s$delete from subscriptions$s$,
        $s$insert into subscription_events (notification_uuid, notification_type) values ('x', 'SUBSCRIBED')$s$,
        $s$update ai_credit_accounts set balance = 100000$s$,
        $s$insert into ai_credit_accounts (parent_id, balance) values ('0f000000-0000-4000-8000-000000000002', 5)$s$,
        $s$insert into ai_credit_ledger (account_id, parent_id, kind, delta, balance_after, idempotency_key) select id, parent_id, 'grant', 1000, 1000, 'forged' from ai_credit_accounts$s$,
        $s$delete from ai_credit_ledger$s$,
        $s$insert into ai_usage_logs (parent_id, operation, outcome) values ('0f000000-0000-4000-8000-000000000002', 'x', 'success')$s$,
        $s$insert into free_quota_usage (parent_id, operation, idempotency_key) values ('0f000000-0000-4000-8000-000000000002', 'reading_passage', 'x')$s$,
        $s$delete from free_quota_usage$s$,
        $s$select ensure_period_grant('0f000000-0000-4000-8000-000000000002')$s$,
        $s$select reserve_credits('0f000000-0000-4000-8000-000000000002', null, 'story_generation', 'k')$s$,
        $s$select release_credits('0f000000-0000-4000-8000-000000000002', 'k')$s$,
        $s$select capture_credits('0f000000-0000-4000-8000-000000000002', 'k')$s$,
        $s$select consume_free_quota('0f000000-0000-4000-8000-000000000002', null, 'reading_passage', 'k')$s$,
        $s$select release_free_quota('0f000000-0000-4000-8000-000000000002', 'k')$s$,
        $s$select set_active_children('0f000000-0000-4000-8000-000000000002', array['c0000000-0002-4000-8000-000000000003']::uuid[])$s$,
        $s$select reconcile_active_children('0f000000-0000-4000-8000-000000000002')$s$,
        $s$select effective_plan('0f000000-0000-4000-8000-000000000002')$s$,
        $s$select apply_subscription_state('0f000000-0000-4000-8000-000000000002', 'forged', 'forged', 'com.anees.family.annual', 'active', 'production', now(), now(), now() + interval '1 year')$s$
    ]
    loop
        begin
            execute stmt;
            raise exception 'FAIL: a signed-in parent could run: %', stmt;
        exception when insufficient_privilege then
            null;
        end;
    end loop;
    raise notice 'pass  a signed-in parent can write none of the new tables and call none of the functions';
end $$;
rollback;

-- The service role: functions yes; balances and the ledger only through them.
begin;
set local role service_role;
do $$
begin
    assert effective_plan('0f000000-0000-4000-8000-000000000002') = 'plus';

    insert into ai_usage_logs (parent_id, operation, model, total_tokens, duration_ms, outcome)
    values ('0f000000-0000-4000-8000-000000000002', 'story_generation', 'test-model', 900, 1200, 'success');
    insert into subscription_events (notification_uuid, notification_type, subtype)
    values ('n-0001', 'SUBSCRIBED', 'INITIAL_BUY');

    begin
        update ai_credit_accounts set balance = 100000;
        raise exception 'FAIL: the service role can set a balance directly';
    exception when insufficient_privilege then null;
    end;
    begin
        update ai_credit_ledger set delta = 0;
        raise exception 'FAIL: the service role can edit the ledger';
    exception when insufficient_privilege then null;
    end;

    raise notice 'pass  the service role calls the functions but cannot edit balances or the ledger';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  Credits: grant, reserve, capture, release, idempotency
-- ----------------------------------------------------------------------------

do $$
declare
    p   uuid := '0f000000-0000-4000-8000-000000000002';
    c1  uuid := 'c0000000-0002-4000-8000-000000000001';
    r   jsonb;
    n   int;
begin
    assert pg_temp.balance(p) = 400, format('plus should start with 400, saw %s', pg_temp.balance(p));

    perform ensure_period_grant(p);
    perform ensure_period_grant(p);
    select count(*) into n from ai_credit_ledger where parent_id = p and kind = 'grant';
    assert n = 1, format('a period is granted once, saw %s grants', n);
    assert pg_temp.balance(p) = 400;

    r := reserve_credits(p, c1, 'story_generation', 'act-1');
    assert r ->> 'status' = 'reserved' and (r ->> 'cost')::int = 10, r::text;
    assert pg_temp.balance(p) = 390;

    r := reserve_credits(p, c1, 'story_generation', 'act-1');
    assert r ->> 'status' = 'in_progress', format('a replay while running: %s', r);
    assert pg_temp.balance(p) = 390, 'a replay must not charge again';

    r := capture_credits(p, 'act-1', 'story:abc');
    assert r ->> 'status' = 'captured', r::text;

    r := reserve_credits(p, c1, 'story_generation', 'act-1');
    assert r ->> 'status' = 'captured' and r ->> 'result_ref' = 'story:abc',
        format('a replay after capture should return the stored result: %s', r);
    assert pg_temp.balance(p) = 390;

    r := release_credits(p, 'act-1', 'too late');
    assert r ->> 'status' = 'captured', 'a captured reservation cannot be released';
    assert pg_temp.balance(p) = 390;

    r := capture_credits(p, 'act-1', 'story:other');
    assert r ->> 'result_ref' = 'story:abc', 'a second capture must not overwrite the result';

    r := reserve_credits(p, c1, 'reading_passage', 'act-2');
    assert pg_temp.balance(p) = 385;
    r := release_credits(p, 'act-2', 'ai_failed');
    assert r ->> 'status' = 'released' and pg_temp.balance(p) = 390, 'release should give the cost back';
    r := release_credits(p, 'act-2', 'ai_failed');
    assert r ->> 'status' = 'released' and pg_temp.balance(p) = 390, 'a second release must not give it back twice';
    r := reserve_credits(p, c1, 'reading_passage', 'act-2');
    assert r ->> 'status' = 'released', 'a released key cannot be reserved again';
    r := capture_credits(p, 'act-2', 'x');
    assert r ->> 'status' = 'released', 'a released key cannot be captured';

    r := capture_credits(p, 'never-reserved', 'x');
    assert r ->> 'status' = 'not_reserved';

    r := reserve_credits(p, 'c0000000-0002-4000-8000-000000000003', 'story_generation', 'act-3');
    assert r ->> 'status' = 'child_paused', format('a paused child: %s', r);
    r := reserve_credits(p, 'c0000000-0001-4000-8000-000000000001', 'story_generation', 'act-4');
    assert r ->> 'status' = 'not_your_child', format('another family''s child: %s', r);
    r := reserve_credits('0f000000-0000-4000-8000-000000000001', 'c0000000-0001-4000-8000-000000000001',
                         'story_generation', 'act-5');
    assert r ->> 'status' = 'no_credits', format('the free plan has no credits: %s', r);

    begin
        perform reserve_credits(p, c1, 'made_up_operation', 'act-6');
        raise exception 'FAIL: an unknown operation was charged';
    exception when invalid_parameter_value then null;
    end;

    assert pg_temp.balance(p) = (select sum(delta) from ai_credit_ledger where parent_id = p),
        'the balance must equal the sum of the ledger';

    raise notice 'pass  credits reserve, capture and release once per key; replays return the stored result';
end $$;

-- A cost change in credit_costs applies to the next reservation.
do $$
declare p uuid := '0f000000-0000-4000-8000-000000000002'; r jsonb;
begin
    update credit_costs set cost = 7 where operation = 'writing_correction';
    r := reserve_credits(p, 'c0000000-0002-4000-8000-000000000001', 'writing_correction', 'act-cost');
    assert (r ->> 'cost')::int = 7, format('expected the configured cost 7: %s', r);
    perform release_credits(p, 'act-cost');
    update credit_costs set cost = 2 where operation = 'writing_correction';
    raise notice 'pass  editing credit_costs changes what the next action costs';
end $$;

-- ----------------------------------------------------------------------------
--  Insufficient credits; the balance never goes negative
-- ----------------------------------------------------------------------------

select pg_temp.subscribe('0f000000-0000-4000-8000-000000000005', 'tr-orig', 'com.anees.plus.monthly',
                         expires => now() + interval '6 days', trial => true);

do $$
declare
    p uuid := '0f000000-0000-4000-8000-000000000005';
    r jsonb;
    i int;
begin
    assert pg_temp.balance(p) = 80, format('a Plus trial grants 80, saw %s', pg_temp.balance(p));
    assert (select period_end from ai_credit_accounts where parent_id = p)
         = (select expires_at from subscriptions where original_transaction_id = 'tr-orig'),
        'a trial period ends when the trial does';

    for i in 1..8 loop
        r := reserve_credits(p, null, 'story_generation', 'tr-' || i);
        assert r ->> 'status' = 'reserved', r::text;
    end loop;
    assert pg_temp.balance(p) = 0;

    r := reserve_credits(p, null, 'story_generation', 'tr-9');
    assert r ->> 'status' = 'insufficient_credits' and (r ->> 'balance')::int = 0, r::text;
    assert pg_temp.balance(p) = 0;

    begin
        update ai_credit_accounts set balance = -1 where parent_id = p;
        raise exception 'FAIL: a negative balance was stored';
    exception when check_violation then null;
    end;

    raise notice 'pass  insufficient credits are refused and the balance cannot go below zero';
end $$;

-- ----------------------------------------------------------------------------
--  The ledger is append-only
-- ----------------------------------------------------------------------------

do $$
begin
    begin
        update ai_credit_ledger set delta = delta where parent_id = '0f000000-0000-4000-8000-000000000002';
        raise exception 'FAIL: a ledger row was updated';
    exception when insufficient_privilege then null;
    end;
    begin
        delete from ai_credit_ledger where parent_id = '0f000000-0000-4000-8000-000000000002';
        raise exception 'FAIL: a ledger row was deleted';
    exception when insufficient_privilege then null;
    end;
    begin
        truncate ai_credit_ledger;
        raise exception 'FAIL: the ledger was truncated';
    exception when insufficient_privilege then null;
    end;
    raise notice 'pass  the ledger refuses update, delete and truncate, even from the owner';
end $$;

-- ----------------------------------------------------------------------------
--  Monthly and annual periods; expiry of unused credits; rollover
-- ----------------------------------------------------------------------------

do $$
declare
    p   uuid := '0f000000-0000-4000-8000-000000000002';
    sub subscriptions;
    acc ai_credit_accounts;
begin
    select * into sub from subscriptions where original_transaction_id = 'pl-orig';
    select * into acc from ai_credit_accounts where parent_id = p;
    assert acc.period_start = sub.period_anchor_at and acc.period_end = sub.expires_at,
        'a monthly plan''s credit period is its billing month';
    raise notice 'pass  a monthly plan''s credit period is its billing month';
end $$;

select pg_temp.subscribe('0f000000-0000-4000-8000-000000000006', 'an-orig', 'com.anees.plus.annual',
                         anchor => now() - interval '40 days',
                         expires => now() - interval '40 days' + interval '1 year');

do $$
declare
    p   uuid := '0f000000-0000-4000-8000-000000000006';
    sub subscriptions;
    acc ai_credit_accounts;
    n   int;
begin
    select * into sub from subscriptions where original_transaction_id = 'an-orig';
    select * into acc from ai_credit_accounts where parent_id = p;
    assert acc.balance = 400, format('annual: first grant 400, saw %s', acc.balance);
    assert acc.period_start = sub.period_anchor_at + interval '1 month',
        'annual: 40 days in, the period is the second monthly anniversary';
    assert acc.period_end = sub.period_anchor_at + interval '2 months';

    perform reserve_credits(p, null, 'story_generation', 'an-1');
    perform capture_credits(p, 'an-1', 'story:1');
    assert pg_temp.balance(p) = 390;

    -- A month passes.
    -- (1 month and 1 day, so the new period starts at a different instant.)
    update subscriptions set period_anchor_at = period_anchor_at - interval '1 month 1 day'
     where original_transaction_id = 'an-orig';
    update ai_credit_accounts set period_end = now() - interval '1 second' where parent_id = p;

    perform ensure_period_grant(p);
    assert pg_temp.balance(p) = 400, format('next month: unused credits expire, 400 granted; saw %s', pg_temp.balance(p));
    select count(*) into n from ai_credit_ledger where parent_id = p and kind = 'expire' and delta = -390;
    assert n = 1, 'the 390 unused credits should be recorded as expired';
    perform ensure_period_grant(p);
    assert pg_temp.balance(p) = 400, 'lazily granted once, however often it is asked';

    -- Rollover is configuration: allow 100 to carry over.
    update plan_limits set rollover_max_credits = 100 where plan = 'plus';
    perform reserve_credits(p, null, 'story_generation', 'an-2');
    perform capture_credits(p, 'an-2', 'story:2');
    -- (1 month and 1 day, so the new period starts at a different instant.)
    update subscriptions set period_anchor_at = period_anchor_at - interval '1 month 1 day'
     where original_transaction_id = 'an-orig';
    update ai_credit_accounts set period_end = now() - interval '1 second' where parent_id = p;
    perform ensure_period_grant(p);
    assert pg_temp.balance(p) = 500, format('with rollover 100: 100 kept + 400 granted; saw %s', pg_temp.balance(p));
    update plan_limits set rollover_max_credits = 0 where plan = 'plus';

    assert pg_temp.balance(p) = (select sum(delta) from ai_credit_ledger where parent_id = p),
        'the balance must equal the sum of the ledger';

    raise notice 'pass  annual plans get a grant each monthly anniversary; unused credits expire; rollover is configurable';
end $$;

-- ----------------------------------------------------------------------------
--  Billing grace period and billing retry
-- ----------------------------------------------------------------------------

select pg_temp.subscribe('0f000000-0000-4000-8000-00000000000a', 'gr-orig', 'com.anees.plus.monthly',
                         anchor => now() - interval '32 days', expires => now() - interval '1 day',
                         state => 'grace_period', grace => now() + interval '5 days');

do $$
declare p uuid := '0f000000-0000-4000-8000-00000000000a'; n int;
begin
    assert effective_plan(p) = 'plus', 'access continues during the billing grace period';
    select count(*) into n from ai_credit_ledger where parent_id = p and kind = 'grant';
    assert n = 0, 'no new credits are granted until the renewal is paid';

    perform pg_temp.subscribe(p, 'gr-orig', 'com.anees.plus.monthly',
                              anchor => now() - interval '32 days', expires => now() - interval '1 day',
                              state => 'billing_retry');
    assert effective_plan(p) = 'free', 'billing retry without grace ends access';

    raise notice 'pass  billing grace keeps access without new credits; retry without grace ends it';
end $$;

-- ----------------------------------------------------------------------------
--  Upgrade Plus → Family, then refund
-- ----------------------------------------------------------------------------

select pg_temp.subscribe('0f000000-0000-4000-8000-000000000007', 'up-orig', 'com.anees.plus.monthly',
                         anchor => now() - interval '5 days');
select pg_temp.child('c0000000-0007-4000-8000-000000000001', '0f000000-0000-4000-8000-000000000007', 'أنس', 30);
select pg_temp.child('c0000000-0007-4000-8000-000000000002', '0f000000-0000-4000-8000-000000000007', 'جود', 20);
select pg_temp.child('c0000000-0007-4000-8000-000000000003', '0f000000-0000-4000-8000-000000000007', 'تالا', 10);

do $$
declare
    p uuid := '0f000000-0000-4000-8000-000000000007';
    r jsonb;
    n int;
begin
    assert pg_temp.balance(p) = 400;
    assert pg_temp.paused('c0000000-0007-4000-8000-000000000003'), 'plus: the third child starts paused';

    perform reserve_credits(p, 'c0000000-0007-4000-8000-000000000001', 'story_generation', 'up-1');
    perform capture_credits(p, 'up-1', 'story:up');

    r := pg_temp.subscribe(p, 'up-orig', 'com.anees.family.monthly', anchor => now());
    assert r ->> 'plan' = 'family' and r ->> 'previous_plan' = 'plus', r::text;
    assert pg_temp.balance(p) = 790, format('upgrade grants the 400 difference: expected 790, saw %s', pg_temp.balance(p));
    assert not pg_temp.paused('c0000000-0007-4000-8000-000000000003'), 'the upgrade resumes the paused child';

    -- The same notification again, and a lazy check: no second top-up.
    perform pg_temp.subscribe(p, 'up-orig', 'com.anees.family.monthly', anchor => now());
    perform ensure_period_grant(p);
    assert pg_temp.balance(p) = 790, format('a repeated upgrade must not top up twice; saw %s', pg_temp.balance(p));
    select count(*) into n from ai_credit_ledger where parent_id = p and reason = 'upgrade';
    assert n = 1;

    -- Refund: premium ends now and the balance goes to zero.
    r := pg_temp.subscribe(p, 'up-orig', 'com.anees.family.monthly', anchor => now(), state => 'revoked');
    assert effective_plan(p) = 'free', 'a refund ends premium immediately';
    assert pg_temp.balance(p) = 0, 'a refund zeroes the balance';
    select count(*) into n from ai_credit_ledger where parent_id = p and kind = 'revoke' and delta = -790;
    assert n = 1, 'the zeroing is a revoke entry in the ledger';
    assert not pg_temp.paused('c0000000-0007-4000-8000-000000000001'), 'the oldest child stays active';
    assert pg_temp.paused('c0000000-0007-4000-8000-000000000002')
       and pg_temp.paused('c0000000-0007-4000-8000-000000000003'), 'the newer children are paused';
    assert (select paused_reason from children where id = 'c0000000-0007-4000-8000-000000000002') = 'plan_change';

    r := reserve_credits(p, 'c0000000-0007-4000-8000-000000000001', 'story_generation', 'up-2');
    assert r ->> 'status' = 'no_credits', r::text;

    -- A redelivered refund changes nothing.
    perform pg_temp.subscribe(p, 'up-orig', 'com.anees.family.monthly', anchor => now(), state => 'revoked');
    select count(*) into n from ai_credit_ledger where parent_id = p and kind = 'revoke';
    assert n = 1;

    assert pg_temp.balance(p) = (select sum(delta) from ai_credit_ledger where parent_id = p);
    raise notice 'pass  an upgrade tops up the difference once; a refund ends premium and zeroes the balance';
end $$;

-- ----------------------------------------------------------------------------
--  Restore onto another account is refused
-- ----------------------------------------------------------------------------

do $$
declare r jsonb;
begin
    r := pg_temp.subscribe('0f000000-0000-4000-8000-000000000008', 'pl-orig', 'com.anees.plus.monthly');
    assert r ->> 'status' = 'claimed_by_other'
       and r ->> 'owner_parent_id' = '0f000000-0000-4000-8000-000000000002', r::text;
    assert (select parent_id from subscriptions where original_transaction_id = 'pl-orig')
         = '0f000000-0000-4000-8000-000000000002', 'the subscription must stay with its account';
    assert effective_plan('0f000000-0000-4000-8000-000000000008') = 'free';
    raise notice 'pass  a subscription linked to one account cannot be claimed by another';
end $$;

-- ----------------------------------------------------------------------------
--  Expiry keeps the balance; the parent chooses who stays active (30 days)
-- ----------------------------------------------------------------------------

do $$
declare
    p  uuid := '0f000000-0000-4000-8000-000000000003';
    c1 uuid := 'c0000000-0003-4000-8000-000000000001';
    c2 uuid := 'c0000000-0003-4000-8000-000000000002';
    c3 uuid := 'c0000000-0003-4000-8000-000000000003';
    r  jsonb;
begin
    assert pg_temp.balance(p) = 800;

    -- Cancelled earlier (auto_renew off) and now past expiry.
    r := pg_temp.subscribe(p, 'fa-orig', 'com.anees.family.monthly',
                           anchor => now() - interval '1 month 1 minute',
                           expires => now() - interval '1 minute', state => 'expired');
    assert effective_plan(p) = 'free';
    assert pg_temp.balance(p) = 800, 'expiry keeps the balance';
    assert (r -> 'children' ->> 'active')::int = 1, r::text;
    assert not pg_temp.paused(c1), 'the oldest child stays active';
    r := reserve_credits(p, c1, 'story_generation', 'fa-1');
    assert r ->> 'status' = 'no_credits', 'an expired balance cannot be spent';
    assert pg_temp.balance(p) = 800;

    r := set_active_children(p, array[c1, c2]);
    assert r ->> 'status' = 'invalid_selection', 'more children than the limit';
    r := set_active_children(p, array['c0000000-0002-4000-8000-000000000001']::uuid[]);
    assert r ->> 'status' = 'not_your_child', r::text;
    r := set_active_children(p, array[c1]);
    assert r ->> 'status' = 'unchanged', 'choosing the current set changes nothing';

    -- First choice after the expiry: allowed.
    r := set_active_children(p, array[c3]);
    assert r ->> 'status' = 'switched', r::text;
    assert not pg_temp.paused(c3) and pg_temp.paused(c1);
    assert (select paused_reason from children where id = c1) = 'parent_choice';

    -- Again straight away: refused until 30 days pass.
    r := set_active_children(p, array[c2]);
    assert r ->> 'status' = 'switch_too_soon', r::text;
    assert (r ->> 'next_allowed_at')::timestamptz > now() + interval '29 days';

    -- The 30 days are configuration.
    update plan_limits set active_switch_days = 0 where plan = 'free';
    r := set_active_children(p, array[c2]);
    assert r ->> 'status' = 'switched', 'with active_switch_days 0 the switch is allowed';
    update plan_limits set active_switch_days = 30 where plan = 'free';

    -- 31 days later.
    update children set active_changed_at = now() - interval '31 days' where parent_id = p;
    r := set_active_children(p, array[c1]);
    assert r ->> 'status' = 'switched', r::text;

    -- Resubscribe to Plus: a second slot opens and is filled at once.
    r := pg_temp.subscribe(p, 'fa-orig-2', 'com.anees.plus.monthly');
    assert (select count(*) from children where parent_id = p and paused_at is null) = 2;
    r := set_active_children(p, array[c1, c3]);
    assert r ->> 'status' = 'switch_too_soon', 'a switch was made today';

    -- That Plus subscription is refunded; the newest active child is paused.
    -- The parent did not cause this, so they may choose again at once.
    -- (The last switch is moved a minute back: in this test everything shares
    -- one transaction, so now() would make the switch and the pause the same
    -- instant.)
    update children set active_changed_at = active_changed_at - interval '1 minute' where parent_id = p;
    r := pg_temp.subscribe(p, 'fa-orig-2', 'com.anees.plus.monthly', state => 'revoked');
    r := set_active_children(p, array[c3]);
    assert r ->> 'status' = 'switched', format('choice after a downgrade should be allowed: %s', r);

    raise notice 'pass  expiry keeps the balance; the parent picks active children at most once per 30 days';
end $$;

do $$
declare r jsonb;
begin
    r := set_active_children('0f000000-0000-4000-8000-000000000002',
                             array['c0000000-0002-4000-8000-000000000001',
                                   'c0000000-0002-4000-8000-000000000002']::uuid[]);
    assert r ->> 'status' = 'unchanged', r::text;

    -- One child on the free plan: everyone fits, nothing to switch.
    perform pg_temp.child('c0000000-0008-4000-8000-000000000001', '0f000000-0000-4000-8000-000000000008', 'وحيد', 5);
    r := set_active_children('0f000000-0000-4000-8000-000000000008',
                             array['c0000000-0008-4000-8000-000000000001']::uuid[]);
    assert r ->> 'status' = 'nothing_to_switch', r::text;
    raise notice 'pass  there is nothing to switch when every child fits the plan';
end $$;

-- ----------------------------------------------------------------------------
--  Local subscription rows count only when accept_local_subscriptions is on
-- ----------------------------------------------------------------------------

select pg_temp.subscribe('0f000000-0000-4000-8000-000000000004', 'lo-orig', 'com.anees.plus.monthly', env => 'local');
select pg_temp.child('c0000000-0004-4000-8000-000000000001', '0f000000-0000-4000-8000-000000000004', 'تميم', 30);
select pg_temp.child('c0000000-0004-4000-8000-000000000002', '0f000000-0000-4000-8000-000000000004', 'لمى', 20);

do $$
declare
    p uuid := '0f000000-0000-4000-8000-000000000004';
    r jsonb;
begin
    -- Flag off (as shipped).
    assert effective_plan(p) = 'free', 'a local row must not count while the flag is off';
    assert max_active_children(p) = 1;
    assert pg_temp.paused('c0000000-0004-4000-8000-000000000002'),
        'a local row must not give an extra active-child slot while the flag is off';
    assert coalesce(pg_temp.balance(p), 0) = 0, 'a local row must not grant credits while the flag is off';
    r := reserve_credits(p, 'c0000000-0004-4000-8000-000000000001', 'story_generation', 'lo-1');
    assert r ->> 'status' = 'no_credits', r::text;

    -- xcode rows follow the same rule.
    assert not subscription_counts('xcode'), 'xcode rows must not count while the flag is off';
    assert subscription_counts('production') and subscription_counts('sandbox');

    -- Flag on (what supabase/seed-local does).
    update feature_configurations set enabled = true
     where feature = 'accept_local_subscriptions' and plan is null;
    assert effective_plan(p) = 'plus', 'with the flag on, the local row counts';
    assert effective_plan(p, false) = 'free', 'the backend can still refuse local rows (APP_ENV not local)';
    assert subscription_counts('xcode');

    perform pg_temp.child('c0000000-0004-4000-8000-000000000003', p, 'زيد', 10);
    assert not pg_temp.paused('c0000000-0004-4000-8000-000000000003'),
        'with the flag on, the local Plus row gives a second active slot';
    r := reserve_credits(p, 'c0000000-0004-4000-8000-000000000001', 'story_generation', 'lo-2');
    assert r ->> 'status' = 'reserved', r::text;
    r := reserve_credits(p, 'c0000000-0004-4000-8000-000000000001', 'story_generation', 'lo-3', false);
    assert r ->> 'status' = 'no_credits', format('backend refusing local rows: %s', r);

    update feature_configurations set enabled = false
     where feature = 'accept_local_subscriptions' and plan is null;
    assert effective_plan(p) = 'free';

    raise notice 'pass  local and xcode rows are ignored unless accept_local_subscriptions is on';
end $$;

-- ----------------------------------------------------------------------------
--  Free quotas
-- ----------------------------------------------------------------------------

do $$
declare
    p  uuid := '0f000000-0000-4000-8000-000000000001';
    c1 uuid := 'c0000000-0001-4000-8000-000000000001';
    c2 uuid := 'c0000000-0001-4000-8000-000000000002';
    r  jsonb;
    i  int;
begin
    -- رفيق القراءة: 3 new passages a week for the account.
    for i in 1..3 loop
        r := consume_free_quota(p, c1, 'reading_passage', 'rp-' || i);
        assert r ->> 'status' = 'consumed', r::text;
    end loop;
    r := consume_free_quota(p, c2, 'reading_passage', 'rp-4');
    assert r ->> 'status' = 'free_quota_reached', 'the reading quota is shared by the account';
    assert (r ->> 'resets_at')::timestamptz > now() + interval '6 days', r::text;

    r := consume_free_quota(p, c1, 'reading_passage', 'rp-1');
    assert r ->> 'status' = 'in_progress' and (r ->> 'replay')::boolean,
        format('a replay while the first use runs counts once: %s', r);
    r := complete_free_quota(p, 'rp-1', 'story:rp-1');
    assert r ->> 'status' = 'completed', r::text;
    r := consume_free_quota(p, c1, 'reading_passage', 'rp-1');
    assert r ->> 'status' = 'completed' and r ->> 'result_ref' = 'story:rp-1',
        format('a replay after completion returns the stored result: %s', r);
    r := release_free_quota(p, 'rp-1');
    assert r ->> 'status' = 'completed', 'a finished use is not given back';

    r := release_free_quota(p, 'rp-2');
    assert r ->> 'status' = 'released';
    r := consume_free_quota(p, c1, 'reading_passage', 'rp-5');
    assert r ->> 'status' = 'consumed', 'a released use is given back';

    r := free_quota_status(p, c1, 'reading_passage');
    assert (r ->> 'remaining')::int = 0 and (r ->> 'allowance')::int = 3, r::text;

    -- لعبة الكلمات: 3 rounds a day for each child.
    for i in 1..3 loop
        r := consume_free_quota(p, c1, 'word_game_round', 'wg-a-' || i);
        assert r ->> 'status' = 'consumed', r::text;
    end loop;
    r := consume_free_quota(p, c1, 'word_game_round', 'wg-a-4');
    assert r ->> 'status' = 'free_quota_reached', r::text;
    r := consume_free_quota(p, c2, 'word_game_round', 'wg-b-1');
    assert r ->> 'status' = 'consumed', 'the game quota is per child';

    -- The allowance is configuration.
    update plan_quotas set allowance = 4 where plan = 'free' and operation = 'word_game_round';
    r := consume_free_quota(p, c1, 'word_game_round', 'wg-a-5');
    assert r ->> 'status' = 'consumed', 'raising the allowance takes effect at once';
    update plan_quotas set allowance = 3 where plan = 'free' and operation = 'word_game_round';

    -- Paying plans have no quota on these.
    r := consume_free_quota('0f000000-0000-4000-8000-000000000002', null, 'reading_passage', 'pl-rp-1');
    assert r ->> 'status' = 'no_quota' and r ->> 'plan' = 'plus', r::text;

    r := consume_free_quota(p, 'c0000000-0002-4000-8000-000000000001', 'word_game_round', 'wg-x');
    assert r ->> 'status' = 'not_your_child', r::text;

    raise notice 'pass  free quotas: 3 passages a week per account, 3 game rounds a day per child, configurable';
end $$;

-- ----------------------------------------------------------------------------
--  A lapsed subscription limits activity before any notification arrives
-- ----------------------------------------------------------------------------

do $$
declare p uuid := '0f000000-0000-4000-8000-000000000002';
begin
    update subscriptions set expires_at = now() - interval '1 minute' where original_transaction_id = 'pl-orig';
    assert child_is_active('c0000000-0002-4000-8000-000000000001'), 'the oldest child stays active';
    assert not child_is_active('c0000000-0002-4000-8000-000000000002'), 'the second child is refused at once';
    update subscriptions set expires_at = now() + interval '20 days' where original_transaction_id = 'pl-orig';
    assert child_is_active('c0000000-0002-4000-8000-000000000002');
    raise notice 'pass  child_is_active follows the plan the family has now, not only stored state';
end $$;

-- ----------------------------------------------------------------------------
--  Upgrade with most of the month's credits spent (300 of 400)
-- ----------------------------------------------------------------------------
--  Prints what the family has afterwards; docs/subscriptions.md discusses it.

insert into auth.users (id, email, raw_user_meta_data) values
    ('0f000000-0000-4000-8000-00000000000b', 'u3@anees.test', '{"name":"ترقية بعد إنفاق"}');
select pg_temp.subscribe('0f000000-0000-4000-8000-00000000000b', 'u3-orig', 'com.anees.plus.monthly',
                         anchor => now() - interval '10 days');

do $$
declare
    p   uuid := '0f000000-0000-4000-8000-00000000000b';
    i   int;
    acc ai_credit_accounts;
    sub subscriptions;
    plus_end timestamptz;
    plus_start timestamptz;
begin
    for i in 1..30 loop
        perform reserve_credits(p, null, 'story_generation', 'u3-' || i);
        perform capture_credits(p, 'u3-' || i, 'story:' || i);
    end loop;
    select * into acc from ai_credit_accounts where parent_id = p;
    assert acc.balance = 100, format('after spending 300 of 400: %s', acc.balance);
    plus_end := acc.period_end;
    plus_start := acc.period_start;
    raise notice 'info  before upgrade: plan plus, balance %, period % → %',
        acc.balance, to_char(acc.period_start, 'YYYY-MM-DD'), to_char(acc.period_end, 'YYYY-MM-DD');

    perform pg_temp.subscribe(p, 'u3-orig', 'com.anees.family.monthly', anchor => now());
    select * into acc from ai_credit_accounts where parent_id = p;
    select * into sub from subscriptions where original_transaction_id = 'u3-orig';

    assert acc.balance = 500, format('100 left + 400 (800 − 400) top-up: expected 500, saw %s', acc.balance);
    assert acc.plan = 'family';
    assert acc.period_start = plus_start, 'the period keeps its start';
    assert acc.period_end = now() + interval '1 month', 'the period now ends a month after the upgrade';
    assert (select count(*) from ai_credit_ledger where parent_id = p and kind = 'expire') = 0,
        'nothing expires at an upgrade';

    raise notice 'info  after upgrade:  plan family, balance %, period % → % (was → %), next grant 800 on %',
        acc.balance, to_char(acc.period_start, 'YYYY-MM-DD'), to_char(acc.period_end, 'YYYY-MM-DD'),
        to_char(plus_end, 'YYYY-MM-DD'), to_char(acc.period_end, 'YYYY-MM-DD');

    -- A month after the upgrade: the first full Family period.
    update subscriptions set period_anchor_at = period_anchor_at - interval '1 month',
                             expires_at = now() + interval '1 month'
     where original_transaction_id = 'u3-orig';
    update ai_credit_accounts set period_end = now() - interval '1 second' where parent_id = p;
    perform ensure_period_grant(p);
    select * into acc from ai_credit_accounts where parent_id = p;
    assert acc.balance = 800, format('first full Family period: 800, saw %s', acc.balance);
    raise notice 'info  one month later: balance % (unused % expired)', acc.balance,
        -(select delta from ai_credit_ledger where parent_id = p and kind = 'expire');

    raise notice 'pass  an upgrade with 300 of 400 spent leaves 500 until a month after the upgrade, then 800';
end $$;

-- ----------------------------------------------------------------------------
--  Credit history, as a parent reads it
-- ----------------------------------------------------------------------------

do $$
declare
    p uuid := '0f000000-0000-4000-8000-000000000002';
    n int;
    kinds text[];
begin
    -- PL: a grant, two captured stories… minus the released reading passage
    -- and the released writing check.
    select count(*), array_agg(distinct kind) into n, kinds from credit_history(p);
    assert kinds @> array['grant', 'spend'], kinds::text;
    assert not exists (select 1 from credit_history(p) h where h.state = 'released'),
        'actions given back are not listed';
    assert not exists (select 1 from credit_history(p) h where h.amount = 0),
        'zero-cost actions are not listed';
    assert (select count(*) from credit_history(p, 1)) = 1, 'page size is respected';
    assert (select min(entry_id) from credit_history(p, 1))
         > (select max(entry_id) from credit_history(p, 30, (select min(entry_id) from credit_history(p, 1)))),
        'before_id pages backwards';

    begin
        set local role authenticated;
        perform * from credit_history(p);
        raise exception 'FAIL: a parent token can call credit_history';
    exception when insufficient_privilege then
        reset role;
    end;
    raise notice 'pass  credit history lists spends, grants and expiries; not failed or free actions';
end $$;

-- ----------------------------------------------------------------------------
--  The service role awards points (0010)
-- ----------------------------------------------------------------------------

begin;
set local role service_role;
do $$
declare
    c uuid := 'c0000000-0002-4000-8000-000000000001';
    before_points int; after_points int;
begin
    select points into before_points from children where id = c;
    perform touch_child_activity(c, 'writing', 8);
    perform touch_child_activity(c, 'game', 20);
    select points into after_points from children where id = c;
    assert after_points = before_points + 28, format('expected +28 points, saw +%s', after_points - before_points);
    raise notice 'pass  the service role awards exactly the points it is given';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  Stale reservations are given back (0012)
-- ----------------------------------------------------------------------------
--  A crashed request is simulated by writing its reservation directly, dated
--  in the past — the ledger cannot be back-dated once written.

create function pg_temp.crashed_reservation(parent uuid, request_key text, cost int, minutes_ago int)
returns void language sql as $$
    update ai_credit_accounts set balance = balance - cost where parent_id = parent;
    insert into ai_credit_ledger (account_id, parent_id, operation, kind, delta, balance_after,
                                  idempotency_key, created_at)
    select id, parent, 'story_generation', 'reserve', -cost, balance, request_key,
           now() - make_interval(mins => minutes_ago)
      from ai_credit_accounts where parent_id = parent;
$$;

do $$
declare
    p   uuid := '0f000000-0000-4000-8000-000000000002';
    b0  int;
    r   jsonb;
    n   int;
begin
    perform ensure_period_grant(p);
    b0 := pg_temp.balance(p);

    perform pg_temp.crashed_reservation(p, 'stale-old', 10, 11);
    perform pg_temp.crashed_reservation(p, 'stale-recent', 10, 5);
    assert pg_temp.balance(p) = b0 - 20;

    -- The family's next use gives back what is older than 10 minutes.
    r := reserve_credits(p, null, 'story_generation', 'after-crash');
    assert r ->> 'status' = 'reserved', r::text;
    assert pg_temp.balance(p) = b0 - 10 - 10, format('11-minute-old reservation returned: expected %s, saw %s', b0 - 20, pg_temp.balance(p));
    select count(*) into n from ai_credit_ledger
     where parent_id = p and idempotency_key = 'stale-old' and kind = 'release' and reason = 'stale';
    assert n = 1, 'the release is recorded, with reason stale';
    assert not exists (select 1 from ai_credit_ledger where idempotency_key = 'stale-recent' and kind = 'release'),
        'a 5-minute-old reservation may still be running and is kept';
    assert not exists (select 1 from ai_credit_ledger where idempotency_key = 'after-crash' and kind = 'release'),
        'a reservation just made is untouched';

    -- A capture that arrives after its reservation was given back changes nothing.
    r := capture_credits(p, 'stale-old', 'story:late');
    assert r ->> 'status' = 'released', r::text;
    assert pg_temp.balance(p) = b0 - 20, 'the family keeps the returned credits';

    -- The window is configuration.
    update billing_settings set int_value = 3 where key = 'stale_reservation_minutes';
    perform ensure_period_grant(p);
    assert exists (select 1 from ai_credit_ledger where idempotency_key = 'stale-recent' and kind = 'release'),
        'with a 3-minute window, the 5-minute-old reservation is returned';
    update billing_settings set int_value = 10 where key = 'stale_reservation_minutes';

    begin
        update billing_settings set int_value = 1 where key = 'stale_reservation_minutes';
        raise exception 'FAIL: a window under 2 minutes could release work still running';
    exception when check_violation then null;
    end;

    -- Captured reservations, however old, are never touched.
    perform release_stale_reservations(null);
    assert not exists (select 1 from ai_credit_ledger r join ai_credit_ledger c
                         on c.idempotency_key = r.idempotency_key and c.account_id = r.account_id
                       where r.kind = 'capture' and c.kind = 'release'),
        'a captured action was released';

    perform release_credits(p, 'after-crash');
    assert pg_temp.balance(p) = (select sum(delta) from ai_credit_ledger where parent_id = p),
        'the balance must equal the sum of the ledger';
    raise notice 'pass  reservations pending over 10 minutes are given back on the next use; the window is configurable';
end $$;

-- Free-quota uses left pending by a crash stop counting too.
do $$
declare
    p uuid := '0f000000-0000-4000-8000-000000000001';
    r jsonb;
begin
    insert into free_quota_usage (parent_id, child_id, operation, idempotency_key, created_at)
    values (p, 'c0000000-0001-4000-8000-000000000001', 'word_game_round', 'crashed-round',
            now() - interval '15 minutes');
    r := release_stale_reservations(p);
    assert (r ->> 'quota_released')::int >= 1, r::text;
    assert (select released_at is not null from free_quota_usage where idempotency_key = 'crashed-round');
    raise notice 'pass  a free-quota use left pending by a crash is given back';
end $$;

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '0f000000-0000-4000-8000-000000000002', true);
do $$
begin
    begin
        perform release_stale_reservations(null);
        raise exception 'FAIL: a parent can run the stale sweep';
    exception when insufficient_privilege then null;
    end;
    begin
        perform count(*) from billing_settings;
    end;
    begin
        update billing_settings set int_value = 1000;
        raise exception 'FAIL: a parent can change billing settings';
    exception when insufficient_privilege then null;
    end;
    raise notice 'pass  only the service role runs the sweep; billing settings are read-only to parents';
end $$;
rollback;

-- ----------------------------------------------------------------------------
--  Account deletion still removes everything
-- ----------------------------------------------------------------------------

do $$
declare p uuid := '0f000000-0000-4000-8000-000000000007';
begin
    assert exists (select 1 from ai_credit_ledger where parent_id = p);
    delete from auth.users where id = p;
    assert not exists (select 1 from parents where id = p);
    assert not exists (select 1 from subscriptions where parent_id = p);
    assert not exists (select 1 from ai_credit_accounts where parent_id = p);
    assert not exists (select 1 from ai_credit_ledger where parent_id = p),
        'the ledger should go with the account';
    assert not exists (select 1 from children where parent_id = p);
    raise notice 'pass  deleting an account removes its subscription, balance and ledger';
end $$;

\echo ''
\echo 'PASS — subscriptions, credits and active-children checks passed.'
