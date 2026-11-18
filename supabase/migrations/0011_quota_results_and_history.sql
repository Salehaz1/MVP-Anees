-- ============================================================================
--  Anees — idempotent free quotas, and the parent-facing credit history
-- ============================================================================
--  1. A free-quota use now records what it produced, the way a credit capture
--     does. A request retried with the same Idempotency-Key then gets the
--     stored result back instead of a second passage — and, more to the point,
--     one key can no longer be replayed for unlimited free passages.
--
--       consumed      new use; call complete_free_quota or release_free_quota
--       completed     replay of a finished use: result_ref is the stored result
--       in_progress   replay while the first request is still running
--       released      replay of a use that failed and was given back
--
--  2. active_switch_state: when the parent may next change which children are
--     active. set_active_children now asks it too, so the 30-day rule is
--     written once and GET /subscription shows exactly what the database
--     will enforce.
--
--  3. credit_history: the ledger as a parent reads it. One line per action
--     (a reservation and its capture are the same spend), grants, expiries
--     and refunds; actions that failed and were given back are left out — they
--     cost nothing.
-- ============================================================================

alter table public.free_quota_usage
    add column completed_at timestamptz,
    add column result_ref   text,
    add constraint free_quota_usage_one_outcome
        check (completed_at is null or released_at is null);

create or replace function public.consume_free_quota(
    target_parent         uuid,
    target_child          uuid,
    operation_name        text,
    request_key           text,
    backend_accepts_local boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_plan     text;
    v_quota    public.plan_quotas;
    v_previous public.free_quota_usage;
    v_used     integer;
    v_oldest   timestamptz;
begin
    if request_key is null or length(request_key) not between 1 and 200 then
        raise exception 'invalid idempotency key' using errcode = '22023';
    end if;

    v_plan := public.effective_plan(target_parent, backend_accepts_local);
    select * into v_quota from public.plan_quotas q
     where q.plan = v_plan and q.operation = operation_name;
    if not found then
        return jsonb_build_object('status', 'no_quota', 'plan', v_plan);
    end if;

    if v_quota.scope = 'child' and target_child is null then
        raise exception 'quota for % is per child; a child is required', operation_name
            using errcode = '22023';
    end if;
    if target_child is not null and not exists (
        select 1 from public.children c where c.id = target_child and c.parent_id = target_parent
    ) then
        return jsonb_build_object('status', 'not_your_child');
    end if;

    perform 1 from public.parents p where p.id = target_parent for update;

    select * into v_previous from public.free_quota_usage u
     where u.parent_id = target_parent and u.idempotency_key = request_key;
    if found then
        return jsonb_build_object(
            'status', case when v_previous.released_at  is not null then 'released'
                           when v_previous.completed_at is not null then 'completed'
                           else 'in_progress' end,
            'result_ref', v_previous.result_ref,
            'replay', true);
    end if;

    select count(*), min(u.created_at) into v_used, v_oldest
      from public.free_quota_usage u
     where u.parent_id = target_parent
       and u.operation = operation_name
       and u.released_at is null
       and u.created_at > now() - make_interval(days => v_quota.window_days)
       and (v_quota.scope = 'account' or u.child_id = target_child);

    if v_used >= v_quota.allowance then
        return jsonb_build_object(
            'status', 'free_quota_reached',
            'used', v_used, 'allowance', v_quota.allowance,
            'window_days', v_quota.window_days, 'scope', v_quota.scope,
            'resets_at', v_oldest + make_interval(days => v_quota.window_days));
    end if;

    insert into public.free_quota_usage (parent_id, child_id, operation, idempotency_key)
    values (target_parent, target_child, operation_name, request_key);

    return jsonb_build_object(
        'status', 'consumed',
        'used', v_used + 1, 'allowance', v_quota.allowance,
        'remaining', v_quota.allowance - v_used - 1);
end;
$$;

-- Marks a use finished and records what it produced.
-- status: completed | released (it had already been given back) | not_found
create or replace function public.complete_free_quota(
    target_parent    uuid,
    request_key      text,
    result_reference text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_row public.free_quota_usage;
begin
    select * into v_row from public.free_quota_usage
     where parent_id = target_parent and idempotency_key = request_key
       for update;
    if not found then
        return jsonb_build_object('status', 'not_found');
    end if;
    if v_row.released_at is not null then
        return jsonb_build_object('status', 'released');
    end if;
    if v_row.completed_at is null then
        update public.free_quota_usage
           set completed_at = now(), result_ref = result_reference
         where id = v_row.id
        returning * into v_row;
    end if;
    return jsonb_build_object('status', 'completed', 'result_ref', v_row.result_ref);
end;
$$;

-- A finished use is not given back, as a captured reservation is not.
create or replace function public.release_free_quota(
    target_parent uuid,
    request_key   text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_row public.free_quota_usage;
begin
    select * into v_row from public.free_quota_usage
     where parent_id = target_parent and idempotency_key = request_key
       for update;
    if not found then
        return jsonb_build_object('status', 'not_found');
    end if;
    if v_row.completed_at is not null then
        return jsonb_build_object('status', 'completed');
    end if;
    if v_row.released_at is null then
        update public.free_quota_usage set released_at = now() where id = v_row.id;
    end if;
    return jsonb_build_object('status', 'released');
end;
$$;

-- ----------------------------------------------------------------------------
--  credit_history
-- ----------------------------------------------------------------------------
--  Newest first, paged by entry id (pass the last id seen as before_id).
--    kind    spend | grant | expire | revoke
--    state   for a spend: captured (done) or pending (still running);
--            failed actions that were given back are not listed
--    reason  for a grant: period | trial | upgrade
--  Zero-cost actions (لعبة الكلمات, the dashboard summary) are not listed.

create or replace function public.credit_history(
    target_parent uuid,
    page_size     integer default 30,
    before_id     bigint  default null
)
returns table (
    entry_id   bigint,
    kind       text,
    operation  text,
    child_id   uuid,
    amount     integer,
    state      text,
    reason     text,
    created_at timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    with spends as (
        select r.id, 'spend'::text as kind, r.operation, r.child_id, r.delta as amount,
               case
                   when exists (select 1 from public.ai_credit_ledger c
                                 where c.account_id = r.account_id and c.kind = 'capture'
                                   and c.idempotency_key = r.idempotency_key) then 'captured'
                   when exists (select 1 from public.ai_credit_ledger c
                                 where c.account_id = r.account_id and c.kind = 'release'
                                   and c.idempotency_key = r.idempotency_key) then 'released'
                   else 'pending'
               end as state,
               null::text as reason, r.created_at
          from public.ai_credit_ledger r
         where r.parent_id = target_parent and r.kind = 'reserve'
    ),
    others as (
        select l.id, l.kind, l.operation, l.child_id, l.delta, 'done'::text, l.reason, l.created_at
          from public.ai_credit_ledger l
         where l.parent_id = target_parent and l.kind in ('grant', 'expire', 'revoke')
    )
    select * from (select * from spends union all select * from others) entries
     where entries.state <> 'released'
       and entries.amount <> 0
       and (before_id is null or entries.id < before_id)
     order by entries.id desc
     limit greatest(1, least(coalesce(page_size, 30), 100));
$$;

-- ----------------------------------------------------------------------------
--  active_switch_state
-- ----------------------------------------------------------------------------
--    can_switch       the family has more children than the limit, and the
--                     30 days (active_switch_days) have passed — or a
--                     downgrade/expiry/refund paused someone since the last
--                     change, which the parent may always answer at once
--    next_allowed_at  null when a change is allowed now
--    nothing_to_switch every child fits; all are active

create or replace function public.active_switch_state(
    target_parent         uuid,
    backend_accepts_local boolean default true
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    v_limit  integer;
    v_days   integer;
    v_total  integer;
    v_last   timestamptz;
    v_exempt boolean;
    v_next   timestamptz;
begin
    select l.max_active_children, l.active_switch_days into v_limit, v_days
      from public.plan_limits l
     where l.plan = public.effective_plan(target_parent, backend_accepts_local);

    select count(*), max(active_changed_at) into v_total, v_last
      from public.children where parent_id = target_parent;

    if v_total <= v_limit then
        return jsonb_build_object('limit', v_limit, 'total', v_total, 'switch_days', v_days,
                                  'nothing_to_switch', true, 'can_switch', false,
                                  'last_switch_at', v_last, 'next_allowed_at', null);
    end if;

    v_exempt := exists (
        select 1 from public.children
         where parent_id = target_parent
           and paused_reason = 'plan_change'
           and (v_last is null or paused_at > v_last));

    if v_last is not null and not v_exempt and now() < v_last + make_interval(days => v_days) then
        v_next := v_last + make_interval(days => v_days);
    end if;

    return jsonb_build_object('limit', v_limit, 'total', v_total, 'switch_days', v_days,
                              'nothing_to_switch', false, 'can_switch', v_next is null,
                              'last_switch_at', v_last, 'next_allowed_at', v_next);
end;
$$;

-- Same contract as in 0009; the timing rule now comes from active_switch_state.
create or replace function public.set_active_children(
    target_parent         uuid,
    child_ids             uuid[],
    backend_accepts_local boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_state   jsonb;
    v_limit   integer;
    v_days    integer;
    v_wanted  uuid[];
    v_current uuid[];
begin
    perform public.reconcile_active_children(target_parent, backend_accepts_local);

    v_state := public.active_switch_state(target_parent, backend_accepts_local);
    v_limit := (v_state ->> 'limit')::integer;
    v_days  := (v_state ->> 'switch_days')::integer;

    if (v_state ->> 'nothing_to_switch')::boolean then
        return jsonb_build_object('status', 'nothing_to_switch', 'limit', v_limit,
                                  'total', (v_state ->> 'total')::integer);
    end if;

    select coalesce(array_agg(distinct x order by x), '{}') into v_wanted
      from unnest(coalesce(child_ids, '{}')) as x;
    if cardinality(v_wanted) = 0
       or cardinality(v_wanted) <> cardinality(child_ids)
       or cardinality(v_wanted) > v_limit then
        return jsonb_build_object('status', 'invalid_selection', 'limit', v_limit);
    end if;

    if exists (
        select 1 from unnest(v_wanted) as x
         where not exists (select 1 from public.children c
                            where c.id = x and c.parent_id = target_parent)
    ) then
        return jsonb_build_object('status', 'not_your_child');
    end if;

    select coalesce(array_agg(id order by id), '{}') into v_current
      from public.children where parent_id = target_parent and paused_at is null;
    if v_current = v_wanted then
        return jsonb_build_object('status', 'unchanged', 'limit', v_limit);
    end if;

    if not (v_state ->> 'can_switch')::boolean then
        return jsonb_build_object('status', 'switch_too_soon',
                                  'next_allowed_at', v_state -> 'next_allowed_at');
    end if;

    update public.children
       set paused_at = now(), paused_reason = 'parent_choice'
     where parent_id = target_parent and paused_at is null and not (id = any (v_wanted));

    update public.children
       set paused_at = null, paused_reason = null
     where parent_id = target_parent and paused_at is not null and id = any (v_wanted);

    update public.children
       set active_changed_at = now()
     where parent_id = target_parent;

    return jsonb_build_object('status', 'switched', 'limit', v_limit,
                              'active', to_jsonb(v_wanted),
                              'next_allowed_at', now() + make_interval(days => v_days));
end;
$$;

do $$
declare
    fn regprocedure;
begin
    foreach fn in array array[
        'public.consume_free_quota(uuid, uuid, text, text, boolean)',
        'public.complete_free_quota(uuid, text, text)',
        'public.release_free_quota(uuid, text)',
        'public.credit_history(uuid, integer, bigint)',
        'public.active_switch_state(uuid, boolean)',
        'public.set_active_children(uuid, uuid[], boolean)'
    ]::regprocedure[]
    loop
        execute format('revoke all on function %s from public, anon, authenticated', fn);
        execute format('grant execute on function %s to service_role', fn);
    end loop;
end
$$;
