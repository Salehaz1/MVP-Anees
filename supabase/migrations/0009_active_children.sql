-- ============================================================================
--  Anees — active children per plan, and applying a subscription change
-- ============================================================================
--  The child limit is enforced here, in the database, because the iOS app
--  creates children by inserting into `children` through PostgREST — no
--  backend request is involved. A trigger on that table reads the limit from
--  plan_limits for the family's current plan (0008's effective_plan, which
--  ignores local rows unless accept_local_subscriptions is on).
--
--  A child is never deleted to make room. A child above the limit is paused:
--  visible in the picker with a lock, dashboard readable, activities refused.
--
--    insert at the limit       → created paused (limit_reached)
--    downgrade/expiry/refund   → the newest active children are paused
--                                (plan_change) until the parent chooses;
--                                the oldest stay active
--    upgrade                   → paused children fill the new slots, oldest
--                                first
--    the parent's choice       → set_active_children, at most once per
--                                plan_limits.active_switch_days, and only when
--                                the family has more children than the limit
--
--  Also here: column-level grants on `children`, so the app can no longer
--  write points, streaks, progress or paused state.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  The trigger
-- ----------------------------------------------------------------------------
--  Security definer so it can read the family's subscription and lock the
--  parent row whoever inserts. The lock serialises inserts per family: two
--  children added at the same moment cannot both take the last slot.

create or replace function public.children_enforce_active_limit()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_limit  integer;
    v_active integer;
begin
    perform 1 from public.parents p where p.id = new.parent_id for update;

    v_limit := public.max_active_children(new.parent_id);
    if v_limit is null then
        raise exception 'plan_limits has no row for the plan of parent %', new.parent_id;
    end if;

    if tg_op = 'INSERT' then
        select count(*) into v_active
          from public.children c
         where c.parent_id = new.parent_id and c.paused_at is null;

        if v_active >= v_limit then
            new.paused_at     := now();
            new.paused_reason := 'limit_reached';
        else
            new.paused_at     := null;
            new.paused_reason := null;
        end if;
        new.active_changed_at := null;
        return new;
    end if;

    -- UPDATE that activates a paused child: there must be a free slot.
    if old.paused_at is not null and new.paused_at is null then
        select count(*) into v_active
          from public.children c
         where c.parent_id = new.parent_id and c.paused_at is null and c.id <> new.id;

        if v_active >= v_limit then
            raise exception 'child_limit_reached'
                using errcode = 'P0001',
                      detail  = format('%s of %s active children', v_active, v_limit);
        end if;
    end if;
    return new;
end;
$$;

create trigger children_active_limit
    before insert or update of paused_at on public.children
    for each row execute function public.children_enforce_active_limit();

-- ----------------------------------------------------------------------------
--  reconcile_active_children — bring stored state in line with the plan
-- ----------------------------------------------------------------------------
--  Over the limit: pause the newest active children (plan_change).
--  Under the limit: resume paused children, oldest first.
--  Called after every subscription change, and by the backend when it reads
--  the family's state (a subscription can lapse with no notification yet).

create or replace function public.reconcile_active_children(
    target_parent         uuid,
    backend_accepts_local boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_limit   integer;
    v_active  integer;
    v_total   integer;
    v_child   uuid;
    v_paused  uuid[] := '{}';
    v_resumed uuid[] := '{}';
begin
    perform 1 from public.parents p where p.id = target_parent for update;
    if not found then
        raise exception 'unknown parent %', target_parent using errcode = '22023';
    end if;

    v_limit := public.max_active_children(target_parent, backend_accepts_local);
    if v_limit is null then
        raise exception 'plan_limits has no row for the plan of parent %', target_parent;
    end if;

    select count(*) filter (where paused_at is null), count(*)
      into v_active, v_total
      from public.children where parent_id = target_parent;

    if v_active > v_limit then
        for v_child in
            select id from public.children
             where parent_id = target_parent and paused_at is null
             order by created_at, id
            offset v_limit
        loop
            update public.children
               set paused_at = now(), paused_reason = 'plan_change'
             where id = v_child;
            v_paused := v_paused || v_child;
        end loop;
    elsif v_active < v_limit then
        for v_child in
            select id from public.children
             where parent_id = target_parent and paused_at is not null
             order by created_at, id
             limit v_limit - v_active
        loop
            update public.children
               set paused_at = null, paused_reason = null
             where id = v_child;
            v_resumed := v_resumed || v_child;
        end loop;
    end if;

    return jsonb_build_object(
        'limit', v_limit,
        'total', v_total,
        'active', least(v_total, v_limit),
        'newly_paused', to_jsonb(v_paused),
        'resumed', to_jsonb(v_resumed));
end;
$$;

-- ----------------------------------------------------------------------------
--  set_active_children — the parent's choice
-- ----------------------------------------------------------------------------
--  status:
--    switched           done; next_allowed_at says when the next change may be
--    unchanged          the chosen set is already the active set (the 30 days
--                       are not used up)
--    nothing_to_switch  every child fits in the plan; all are active
--    switch_too_soon    within active_switch_days of the last change
--    invalid_selection  empty, duplicated, or more children than the limit
--    not_your_child     an id belongs to another family
--
--  The 30 days do not apply to the first choice after a downgrade, expiry or
--  refund paused someone: the parent did not cause that change and must be
--  able to answer it.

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
    v_limit   integer;
    v_days    integer;
    v_total   integer;
    v_wanted  uuid[];
    v_current uuid[];
    v_last    timestamptz;
    v_exempt  boolean;
begin
    -- Persists any lapse first, and takes the family lock.
    perform public.reconcile_active_children(target_parent, backend_accepts_local);

    select l.max_active_children, l.active_switch_days into v_limit, v_days
      from public.plan_limits l
     where l.plan = public.effective_plan(target_parent, backend_accepts_local);

    select count(*) into v_total from public.children where parent_id = target_parent;
    if v_total <= v_limit then
        return jsonb_build_object('status', 'nothing_to_switch', 'limit', v_limit, 'total', v_total);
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

    select max(active_changed_at) into v_last
      from public.children where parent_id = target_parent;
    v_exempt := exists (
        select 1 from public.children
         where parent_id = target_parent
           and paused_reason = 'plan_change'
           and (v_last is null or paused_at > v_last));

    if v_last is not null and not v_exempt
       and now() < v_last + make_interval(days => v_days) then
        return jsonb_build_object('status', 'switch_too_soon',
                                  'next_allowed_at', v_last + make_interval(days => v_days));
    end if;

    -- Pause first, so the activations below fit under the limit.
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

-- ----------------------------------------------------------------------------
--  apply_subscription_state — the one writer of `subscriptions`
-- ----------------------------------------------------------------------------
--  The backend calls this after verifying a signed transaction or an App
--  Store Server Notification. Everything it passes comes from Apple's signed
--  payload; nothing comes from the app.
--
--    • a subscription already linked to another Anees account is refused
--      (status claimed_by_other, with that account's id for a masked email)
--    • refund/revocation (status revoked): premium ends now and a `revoke`
--      ledger row takes the balance to zero
--    • expiry: the balance is kept (unusable while there is no subscription)
--    • upgrade inside a credit period: the difference between the plans'
--      monthly credits is granted now, and the period then runs to the new
--      subscription's first monthly anniversary
--    • then: this period's credits if not yet granted, and the children are
--      brought in line with the new limit
--
--  status: applied | claimed_by_other

create or replace function public.apply_subscription_state(
    target_parent             uuid,
    p_original_transaction_id text,
    p_latest_transaction_id   text,
    p_product_id              text,
    p_status                  text,
    p_environment             text,
    p_original_purchase_at    timestamptz,
    p_period_anchor_at        timestamptz,
    p_expires_at              timestamptz,
    p_grace_until             timestamptz default null,
    p_is_trial                boolean     default false,
    p_auto_renew              boolean     default true,
    p_auto_renew_product_id   text        default null,
    p_app_account_token       uuid        default null,
    p_revoked_at              timestamptz default null,
    backend_accepts_local     boolean     default true
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_product    public.plan_products;
    v_existing   public.subscriptions;
    v_sub        public.subscriptions;
    v_effective  public.subscriptions;
    v_account    public.ai_credit_accounts;
    v_old_limits public.plan_limits;
    v_new_limits public.plan_limits;
    v_before     text;
    v_after      text;
    v_topup      integer;
    v_age        interval;
    v_months     integer;
    v_new_end    timestamptz;
    v_key        text;
    v_children   jsonb;
begin
    select * into v_product from public.plan_products where product_id = p_product_id;
    if not found then
        raise exception 'unknown product %', p_product_id using errcode = '22023';
    end if;

    -- The family lock, shared with the children trigger.
    perform 1 from public.parents p where p.id = target_parent for update;
    if not found then
        raise exception 'unknown parent %', target_parent using errcode = '22023';
    end if;

    select * into v_existing from public.subscriptions
     where original_transaction_id = p_original_transaction_id;
    if found and v_existing.parent_id <> target_parent then
        return jsonb_build_object('status', 'claimed_by_other',
                                  'owner_parent_id', v_existing.parent_id);
    end if;

    v_before := public.effective_plan(target_parent, backend_accepts_local);

    insert into public.subscriptions as s (
        parent_id, original_transaction_id, latest_transaction_id, product_id, plan, period,
        status, environment, app_account_token, original_purchase_at, period_anchor_at,
        expires_at, grace_until, is_trial, auto_renew, auto_renew_product_id, revoked_at)
    values (
        target_parent, p_original_transaction_id, p_latest_transaction_id, p_product_id,
        v_product.plan, v_product.period, p_status, p_environment, p_app_account_token,
        p_original_purchase_at, p_period_anchor_at, p_expires_at, p_grace_until,
        coalesce(p_is_trial, false), coalesce(p_auto_renew, true), p_auto_renew_product_id,
        p_revoked_at)
    on conflict (original_transaction_id) do update set
        latest_transaction_id = excluded.latest_transaction_id,
        product_id            = excluded.product_id,
        plan                  = excluded.plan,
        period                = excluded.period,
        status                = excluded.status,
        environment           = excluded.environment,
        app_account_token     = coalesce(excluded.app_account_token, s.app_account_token),
        original_purchase_at  = excluded.original_purchase_at,
        period_anchor_at      = excluded.period_anchor_at,
        expires_at            = excluded.expires_at,
        grace_until           = excluded.grace_until,
        is_trial              = excluded.is_trial,
        auto_renew            = excluded.auto_renew,
        auto_renew_product_id = excluded.auto_renew_product_id,
        revoked_at            = excluded.revoked_at
    -- Never moves a subscription between accounts, even when two families
    -- race to claim it.
    where s.parent_id = excluded.parent_id
    returning * into v_sub;

    if v_sub.id is null then
        select * into v_existing from public.subscriptions
         where original_transaction_id = p_original_transaction_id;
        return jsonb_build_object('status', 'claimed_by_other',
                                  'owner_parent_id', v_existing.parent_id);
    end if;

    v_account := public.ensure_credit_account(target_parent);

    -- Refund or revocation: premium ends now; the balance goes to zero.
    if p_status = 'revoked' then
        v_key := 'revoke:' || p_original_transaction_id || ':' || coalesce(p_latest_transaction_id, '-');
        if v_account.balance > 0 and not exists (
            select 1 from public.ai_credit_ledger l
             where l.account_id = v_account.id and l.kind = 'revoke' and l.idempotency_key = v_key
        ) then
            insert into public.ai_credit_ledger
                (account_id, parent_id, kind, delta, balance_after, idempotency_key, reason)
            values
                (v_account.id, target_parent, 'revoke', -v_account.balance, 0, v_key, 'refund');
        end if;
        update public.ai_credit_accounts
           set balance = 0, plan = null, subscription_id = null,
               period_start = null, period_end = null
         where id = v_account.id
        returning * into v_account;
    end if;

    v_after     := public.effective_plan(target_parent, backend_accepts_local);
    v_effective := public.effective_subscription(target_parent, backend_accepts_local);

    -- Upgrade inside a credit period: top up by the difference.
    if v_effective.id is not null
       and v_account.subscription_id = v_effective.id
       and v_account.plan is not null
       and v_account.period_end is not null and now() < v_account.period_end then
        select * into v_old_limits from public.plan_limits where plan = v_account.plan;
        select * into v_new_limits from public.plan_limits where plan = v_after;

        if v_new_limits.rank > v_old_limits.rank then
            v_topup := greatest(0, case when v_effective.is_trial
                                        then v_new_limits.trial_credits - v_old_limits.trial_credits
                                        else v_new_limits.monthly_credits - v_old_limits.monthly_credits end);
            v_age     := age(now(), v_effective.period_anchor_at);
            v_months  := greatest(0, (extract(year from v_age) * 12 + extract(month from v_age))::integer);
            v_new_end := least(v_effective.period_anchor_at + make_interval(months => v_months + 1),
                               v_effective.expires_at);
            v_key := 'upgrade:' || v_effective.original_transaction_id || ':'
                     || to_char(v_account.period_start at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
                     || ':' || v_after;

            if not exists (select 1 from public.ai_credit_ledger l
                            where l.account_id = v_account.id and l.kind = 'grant'
                              and l.idempotency_key = v_key) then
                insert into public.ai_credit_ledger
                    (account_id, parent_id, kind, delta, balance_after, idempotency_key, reason)
                values
                    (v_account.id, target_parent, 'grant', v_topup, v_account.balance + v_topup,
                     v_key, 'upgrade');

                update public.ai_credit_accounts
                   set balance = balance + v_topup,
                       plan = v_after, subscription_id = v_effective.id,
                       period_end = v_new_end
                 where id = v_account.id
                returning * into v_account;
            end if;
        end if;
    end if;

    v_account  := public.ensure_period_grant(target_parent, backend_accepts_local);
    v_children := public.reconcile_active_children(target_parent, backend_accepts_local);

    return jsonb_build_object(
        'status', 'applied',
        'subscription_id', v_sub.id,
        'plan', v_after,
        'previous_plan', v_before,
        'balance', v_account.balance,
        'children', v_children);
end;
$$;

-- ----------------------------------------------------------------------------
--  Function access: service role only
-- ----------------------------------------------------------------------------

do $$
declare
    fn regprocedure;
begin
    foreach fn in array array[
        'public.reconcile_active_children(uuid, boolean)',
        'public.set_active_children(uuid, uuid[], boolean)',
        'public.apply_subscription_state(uuid, text, text, text, text, text, timestamptz, timestamptz, timestamptz, timestamptz, boolean, boolean, text, uuid, timestamptz, boolean)'
    ]::regprocedure[]
    loop
        execute format('revoke all on function %s from public, anon, authenticated', fn);
        execute format('grant execute on function %s to service_role', fn);
    end loop;
end
$$;

revoke all on function public.children_enforce_active_limit() from public, anon, authenticated;

-- ----------------------------------------------------------------------------
--  children: what the app may write
-- ----------------------------------------------------------------------------
--  The app creates a child with exactly these five columns and never updates
--  one (ios/Anees/Services/SupabaseAuthService.swift createChild). Points,
--  streaks, progress and paused state are the backend's and these functions'
--  to change — with a table-wide grant, any signed-in parent could set their
--  child's points to a million or unpause a child with one PATCH.
--
--  DELETE goes too: a child is never deleted (they are paused instead), and
--  the app has no delete. Account deletion still removes every child — that
--  cascades from auth.users and does not use this grant.
--
--  `revoke all` also clears TRUNCATE, REFERENCES and TRIGGER, which Supabase's
--  default privileges hand to authenticated on every new table.

revoke all on public.children from authenticated;
grant select on public.children to authenticated;
grant insert (parent_id, name, age, avatar, level) on public.children to authenticated;
grant update (name, age, avatar, level) on public.children to authenticated;
