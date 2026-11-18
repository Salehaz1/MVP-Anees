-- ============================================================================
--  Anees — subscriptions, AI credits and free quotas
-- ============================================================================
--  What lives here:
--
--    subscriptions        one row per App Store subscription (keyed on Apple's
--                         original transaction id), written only by the
--                         backend after it has verified Apple's signature
--    subscription_events  App Store Server Notifications, for idempotency and
--                         audit
--    ai_credit_accounts   one shared balance per parent account
--    ai_credit_ledger     every change to that balance, append-only
--    ai_usage_logs        model calls, for cost tracking (never shown in the app)
--    free_quota_usage     what the free allowances in plan_quotas have used
--
--  and the functions that are the only way to change any of it. Each is
--  `security definer` with a pinned search_path and is executable by the
--  service role alone — not by a signed-in parent, not by anon. A parent may
--  read their own subscription, balance, ledger and quota use; nothing more.
--
--  Which subscription rows count
--  -----------------------------
--  `environment` is production | sandbox | xcode | local. local rows are made
--  by supabase/seed-local; xcode rows come from StoreKit testing in Xcode.
--  Neither is a real purchase, so both are ignored unless the global flag
--  feature_configurations.accept_local_subscriptions is true (it is false in
--  the cloud). The backend adds its own condition — APP_ENV must be local —
--  and passes it in as `backend_accepts_local`. `subscription_counts` is the
--  one place that combines the two; every plan, credit and child-limit path
--  goes through it.
--
--  Sandbox rows count: App Review and TestFlight purchase in the sandbox
--  against the production server, and Apple requires that to work.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  Children: paused state
-- ----------------------------------------------------------------------------
--  A child above the plan's limit is paused, never deleted. Their records stay
--  and their dashboard stays readable; activities are refused.
--
--    paused_reason      limit_reached — created when the family was at its limit
--                       plan_change   — paused by a downgrade, expiry or refund
--                       parent_choice — the parent chose other children
--    active_changed_at  set only when the parent changes which children are
--                       active; the 30-day rule counts from the latest one

alter table public.children
    add column paused_at         timestamptz,
    add column paused_reason     text
        check (paused_reason in ('limit_reached', 'plan_change', 'parent_choice')),
    add column active_changed_at timestamptz,
    add constraint children_paused_reason_matches
        check ((paused_at is null) = (paused_reason is null));

create index children_parent_active_idx
    on public.children (parent_id, created_at, id) where paused_at is null;

-- ----------------------------------------------------------------------------
--  subscriptions
-- ----------------------------------------------------------------------------

create table public.subscriptions (
    id                       uuid        primary key default gen_random_uuid(),
    parent_id                uuid        not null references public.parents (id) on delete cascade,
    -- Apple's id for the whole subscription, stable across renewals, upgrades
    -- and downgrades. Unique: one subscription belongs to one Anees account.
    original_transaction_id  text        not null unique check (length(btrim(original_transaction_id)) > 0),
    latest_transaction_id    text,
    product_id               text        not null references public.plan_products (product_id) on update cascade,
    -- Copied from plan_products when the row is written, so history keeps the
    -- plan it was bought as even if the mapping changes later.
    plan                     text        not null references public.plan_limits (plan) on update cascade,
    period                   text        not null check (period in ('monthly', 'annual')),
    status                   text        not null
        check (status in ('active', 'grace_period', 'billing_retry', 'expired', 'revoked')),
    environment              text        not null
        check (environment in ('production', 'sandbox', 'xcode', 'local')),
    -- What the app passed to Apple at purchase: the parent's id.
    app_account_token        uuid,
    original_purchase_at     timestamptz not null,
    -- Purchase date of the latest transaction. Monthly credit periods are
    -- counted from it: a monthly plan's period is the billing month, an annual
    -- plan gets a new period on each monthly anniversary.
    period_anchor_at         timestamptz not null,
    expires_at               timestamptz not null,
    -- End of Apple's billing grace period while a renewal is failing.
    grace_until              timestamptz,
    -- The current transaction is an introductory free trial.
    is_trial                 boolean     not null default false,
    auto_renew               boolean     not null default true,
    -- The product the next renewal will be (a pending downgrade shows here).
    auto_renew_product_id    text,
    revoked_at               timestamptz,
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now()
);

create index subscriptions_parent_idx on public.subscriptions (parent_id);

create trigger subscriptions_set_updated_at before update on public.subscriptions
    for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
--  subscription_events — App Store Server Notifications V2
-- ----------------------------------------------------------------------------
--  Apple retries a notification until it gets a 200, so the same one can
--  arrive several times. notification_uuid makes processing it once a
--  constraint rather than a hope. Only metadata is kept, not the signed
--  payload.

create table public.subscription_events (
    id                       bigint      generated always as identity primary key,
    notification_uuid        text        not null unique,
    notification_type        text        not null,
    subtype                  text,
    environment              text        check (environment in ('production', 'sandbox', 'xcode', 'local')),
    original_transaction_id  text,
    parent_id                uuid        references public.parents (id) on delete set null,
    signed_at                timestamptz,
    received_at              timestamptz not null default now(),
    processed_at             timestamptz,
    outcome                  text,
    metadata                 jsonb       not null default '{}'::jsonb
);

create index subscription_events_original_idx
    on public.subscription_events (original_transaction_id, received_at desc);

-- ----------------------------------------------------------------------------
--  ai_credit_accounts — one balance per family
-- ----------------------------------------------------------------------------
--  `balance` is what can be spent now: reservations are already taken out.
--  The check makes a negative balance impossible, whatever the caller.

create table public.ai_credit_accounts (
    id               uuid        primary key default gen_random_uuid(),
    parent_id        uuid        not null unique references public.parents (id) on delete cascade,
    balance          integer     not null default 0 check (balance >= 0),
    -- The plan and subscription the current period was granted under.
    plan             text        references public.plan_limits (plan) on update cascade,
    subscription_id  uuid        references public.subscriptions (id) on delete set null,
    period_start     timestamptz,
    period_end       timestamptz,
    created_at       timestamptz not null default now(),
    updated_at       timestamptz not null default now()
);

create trigger ai_credit_accounts_set_updated_at before update on public.ai_credit_accounts
    for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
--  ai_credit_ledger — append-only
-- ----------------------------------------------------------------------------
--    grant    +n  a period's credits, a trial, an upgrade top-up
--    reserve  -n  taken before a model call
--    capture   0  the call succeeded; the reservation is final
--    release  +n  the call failed; the reservation goes back
--    expire   -n  unused credits at the end of a period
--    revoke   -n  refund or revocation: the balance goes to zero
--
--  (account_id, idempotency_key, kind) is unique, so one user action can be
--  reserved, captured and released at most once each.
--
--  child_id and parent_id carry no foreign key on purpose: a ledger row can
--  never be updated, so `on delete set null` would make deleting an account
--  impossible. account_id cascades instead, and the immutability trigger lets
--  that one delete through.

create table public.ai_credit_ledger (
    id               bigint      generated always as identity primary key,
    account_id       uuid        not null references public.ai_credit_accounts (id) on delete cascade,
    parent_id        uuid        not null,
    child_id         uuid,
    operation        text,
    kind             text        not null
        check (kind in ('grant', 'reserve', 'capture', 'release', 'expire', 'revoke')),
    delta            integer     not null,
    balance_after    integer     not null check (balance_after >= 0),
    idempotency_key  text        not null check (length(idempotency_key) between 1 and 200),
    -- What a captured operation produced (a story id, an attempt id), so a
    -- replayed request returns it instead of being charged again.
    result_ref       text,
    reason           text,
    created_at       timestamptz not null default now(),
    constraint ai_credit_ledger_once_per_kind unique (account_id, idempotency_key, kind),
    constraint ai_credit_ledger_delta_sign check (
           (kind = 'grant'   and delta >= 0)
        or (kind = 'reserve' and delta <= 0)
        or (kind = 'capture' and delta = 0)
        or (kind = 'release' and delta >= 0)
        or (kind in ('expire', 'revoke') and delta <= 0)
    )
);

create index ai_credit_ledger_account_idx on public.ai_credit_ledger (account_id, created_at desc, id desc);
create index ai_credit_ledger_parent_idx  on public.ai_credit_ledger (parent_id, created_at desc, id desc);

create or replace function public.ai_credit_ledger_immutable()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
    -- The one exception: the account itself is being deleted (account
    -- deletion cascades auth.users → parents → ai_credit_accounts → here).
    if tg_op = 'DELETE' then
        if not exists (select 1 from public.ai_credit_accounts a where a.id = old.account_id) then
            return old;
        end if;
    end if;
    raise exception 'ai_credit_ledger is append-only (% refused)', tg_op
        using errcode = '42501';
end;
$$;

create trigger ai_credit_ledger_no_update
    before update or delete on public.ai_credit_ledger
    for each row execute function public.ai_credit_ledger_immutable();

create trigger ai_credit_ledger_no_truncate
    before truncate on public.ai_credit_ledger
    for each statement execute function public.ai_credit_ledger_immutable();

-- ----------------------------------------------------------------------------
--  ai_usage_logs — what each model call cost us
-- ----------------------------------------------------------------------------

create table public.ai_usage_logs (
    id                 bigint      generated always as identity primary key,
    parent_id          uuid        not null references public.parents (id) on delete cascade,
    child_id           uuid        references public.children (id) on delete cascade,
    operation          text        not null,
    model              text,
    prompt_tokens      integer     check (prompt_tokens >= 0),
    completion_tokens  integer     check (completion_tokens >= 0),
    total_tokens       integer     check (total_tokens >= 0),
    duration_ms        integer     check (duration_ms >= 0),
    outcome            text        not null
        check (outcome in ('success', 'failed', 'invalid_output', 'safety_rejected', 'rate_limited', 'cached')),
    idempotency_key    text,
    created_at         timestamptz not null default now()
);

create index ai_usage_logs_parent_idx on public.ai_usage_logs (parent_id, created_at desc);

-- ----------------------------------------------------------------------------
--  free_quota_usage
-- ----------------------------------------------------------------------------
--  One row per use of a free allowance. Released rows (the model call failed)
--  stop counting. (parent_id, idempotency_key) makes a retried request count
--  once.

create table public.free_quota_usage (
    id               bigint      generated always as identity primary key,
    parent_id        uuid        not null references public.parents (id) on delete cascade,
    child_id         uuid        references public.children (id) on delete cascade,
    operation        text        not null references public.credit_costs (operation) on update cascade,
    idempotency_key  text        not null check (length(idempotency_key) between 1 and 200),
    released_at      timestamptz,
    created_at       timestamptz not null default now(),
    constraint free_quota_usage_once unique (parent_id, idempotency_key)
);

create index free_quota_usage_window_idx
    on public.free_quota_usage (parent_id, operation, created_at desc) where released_at is null;

-- ============================================================================
--  Which rows count, and the plan they give
-- ============================================================================

create or replace function public.local_subscriptions_accepted()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce((
        select f.enabled
          from public.feature_configurations f
         where f.feature = 'accept_local_subscriptions' and f.plan is null
    ), false);
$$;

-- The one rule. production and sandbox always count; local and xcode only
-- when both the database flag and the backend (APP_ENV=local) allow it.
create or replace function public.subscription_counts(
    row_environment       text,
    backend_accepts_local boolean default true
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select case
        when row_environment in ('production', 'sandbox') then true
        when row_environment in ('local', 'xcode')
            then coalesce(backend_accepts_local, false) and public.local_subscriptions_accepted()
        else false
    end;
$$;

-- The subscription that decides the family's plan right now, or a row of
-- nulls when there is none. Entitled means: not revoked, not expired, and
-- either paid through expires_at or inside Apple's billing grace period. A
-- failing renewal without grace (billing_retry, grace_until null) is not
-- entitled. Cancelling only turns auto_renew off; access runs to expires_at.
create or replace function public.effective_subscription(
    target_parent         uuid,
    backend_accepts_local boolean default true
)
returns public.subscriptions
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select s.*
      from public.subscriptions s
      join public.plan_limits l on l.plan = s.plan
     where s.parent_id = target_parent
       and s.status in ('active', 'grace_period', 'billing_retry')
       and s.revoked_at is null
       and greatest(s.expires_at, coalesce(s.grace_until, s.expires_at)) > now()
       and public.subscription_counts(s.environment, backend_accepts_local)
     order by l.rank desc, s.expires_at desc
     limit 1;
$$;

create or replace function public.effective_plan(
    target_parent         uuid,
    backend_accepts_local boolean default true
)
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce((public.effective_subscription(target_parent, backend_accepts_local)).plan, 'free');
$$;

create or replace function public.max_active_children(
    target_parent         uuid,
    backend_accepts_local boolean default true
)
returns integer
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select l.max_active_children
      from public.plan_limits l
     where l.plan = public.effective_plan(target_parent, backend_accepts_local);
$$;

-- Active means: not paused, and among the oldest N unpaused children for the
-- plan the family has *now*. The second half matters when a subscription
-- lapses with no notification yet processed — the stored paused_at has not
-- caught up, but the newest children are already refused.
create or replace function public.child_is_active(
    target_child          uuid,
    backend_accepts_local boolean default true
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select coalesce((
        select c.paused_at is null
           and (select count(*)
                  from public.children o
                 where o.parent_id = c.parent_id
                   and o.paused_at is null
                   and (o.created_at, o.id) < (c.created_at, c.id))
               < coalesce(public.max_active_children(c.parent_id, backend_accepts_local), 0)
          from public.children c
         where c.id = target_child
    ), false);
$$;

-- ============================================================================
--  Credits
-- ============================================================================

create or replace function public.ensure_credit_account(target_parent uuid)
returns public.ai_credit_accounts
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_account public.ai_credit_accounts;
begin
    insert into public.ai_credit_accounts (parent_id) values (target_parent)
    on conflict (parent_id) do nothing;

    select * into v_account
      from public.ai_credit_accounts
     where parent_id = target_parent
       for update;
    return v_account;
end;
$$;

-- Grants the current period's credits if they have not been granted yet.
-- Called lazily — on the next use, the next /credits read, or a subscription
-- change — so annual plans get their monthly grant without a scheduler.
--
-- Nothing is granted while the family has no entitled subscription, or while
-- it is past expires_at (grace period: access continues, no new credits until
-- Apple confirms the renewal). At a period change, the unused balance above
-- the plan's rollover allowance expires first.
--
-- Returns the account row, locked for the rest of the transaction.
create or replace function public.ensure_period_grant(
    target_parent         uuid,
    backend_accepts_local boolean default true
)
returns public.ai_credit_accounts
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_account public.ai_credit_accounts;
    v_sub     public.subscriptions;
    v_limits  public.plan_limits;
    v_age     interval;
    v_months  integer;
    v_start   timestamptz;
    v_end     timestamptz;
    v_amount  integer;
    v_carried integer;
    v_key     text;
begin
    v_account := public.ensure_credit_account(target_parent);

    v_sub := public.effective_subscription(target_parent, backend_accepts_local);
    if v_sub.id is null or now() >= v_sub.expires_at then
        return v_account;
    end if;

    -- The current period is already granted — for this subscription. A window
    -- left open by a subscription that has since expired or been replaced
    -- does not count.
    if v_account.period_end is not null and now() < v_account.period_end
       and v_account.subscription_id = v_sub.id then
        return v_account;
    end if;

    select * into strict v_limits from public.plan_limits where plan = v_sub.plan;

    v_age    := age(now(), v_sub.period_anchor_at);
    v_months := greatest(0, (extract(year from v_age) * 12 + extract(month from v_age))::integer);
    v_start  := v_sub.period_anchor_at + make_interval(months => v_months);
    v_end    := least(v_sub.period_anchor_at + make_interval(months => v_months + 1), v_sub.expires_at);
    v_key    := 'period:' || v_sub.original_transaction_id || ':'
                || to_char(v_start at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"');

    -- Already granted (the window was moved by an upgrade): adopt the window.
    if exists (select 1 from public.ai_credit_ledger l
                where l.account_id = v_account.id and l.kind = 'grant' and l.idempotency_key = v_key) then
        update public.ai_credit_accounts
           set period_start = v_start, period_end = v_end,
               plan = v_sub.plan, subscription_id = v_sub.id
         where id = v_account.id
        returning * into v_account;
        return v_account;
    end if;

    v_amount  := case when v_sub.is_trial then v_limits.trial_credits else v_limits.monthly_credits end;
    v_carried := least(v_account.balance, v_limits.rollover_max_credits);

    if v_account.balance > v_carried then
        insert into public.ai_credit_ledger
            (account_id, parent_id, kind, delta, balance_after, idempotency_key, reason)
        values
            (v_account.id, target_parent, 'expire', v_carried - v_account.balance, v_carried,
             'expire:' || v_key, 'period_end');
    end if;

    insert into public.ai_credit_ledger
        (account_id, parent_id, kind, delta, balance_after, idempotency_key, reason)
    values
        (v_account.id, target_parent, 'grant', v_amount, v_carried + v_amount, v_key,
         case when v_sub.is_trial then 'trial' else 'period' end);

    update public.ai_credit_accounts
       set balance = v_carried + v_amount,
           plan = v_sub.plan, subscription_id = v_sub.id,
           period_start = v_start, period_end = v_end
     where id = v_account.id
    returning * into v_account;

    return v_account;
end;
$$;

-- Takes the operation's cost out of the balance before the model is called.
--
-- Returns {status, cost, balance, result_ref?}. status is one of
--   reserved              taken; call capture_credits or release_credits next
--   captured              replay of a finished action: return result_ref, charge nothing
--   in_progress           replay while the first request is still running
--   released              replay of an action that failed; the client needs a new key
--   insufficient_credits  not enough balance
--   no_credits            no entitled subscription (free, expired, refunded)
--   child_paused          the child is not active on the family's plan
--   not_your_child        the child belongs to another account
create or replace function public.reserve_credits(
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
    v_cost         integer;
    v_account      public.ai_credit_accounts;
    v_sub          public.subscriptions;
    v_child_parent uuid;
    v_previous     public.ai_credit_ledger;
begin
    if request_key is null or length(request_key) not between 1 and 200 then
        raise exception 'invalid idempotency key' using errcode = '22023';
    end if;

    select c.cost into v_cost from public.credit_costs c where c.operation = operation_name;
    if not found then
        raise exception 'unknown operation %', operation_name using errcode = '22023';
    end if;

    -- Locks the account row: reservations for one family run one at a time.
    v_account := public.ensure_period_grant(target_parent, backend_accepts_local);

    -- Replays first. The same user action is never charged twice.
    select * into v_previous from public.ai_credit_ledger l
     where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'capture';
    if found then
        return jsonb_build_object('status', 'captured', 'result_ref', v_previous.result_ref,
                                  'cost', 0, 'balance', v_account.balance);
    end if;
    if exists (select 1 from public.ai_credit_ledger l
                where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'release') then
        return jsonb_build_object('status', 'released', 'balance', v_account.balance);
    end if;
    if exists (select 1 from public.ai_credit_ledger l
                where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'reserve') then
        return jsonb_build_object('status', 'in_progress', 'balance', v_account.balance);
    end if;

    if target_child is not null then
        select c.parent_id into v_child_parent from public.children c where c.id = target_child;
        if v_child_parent is distinct from target_parent then
            return jsonb_build_object('status', 'not_your_child');
        end if;
        if not public.child_is_active(target_child, backend_accepts_local) then
            return jsonb_build_object('status', 'child_paused');
        end if;
    end if;

    v_sub := public.effective_subscription(target_parent, backend_accepts_local);
    if v_sub.id is null then
        return jsonb_build_object('status', 'no_credits', 'balance', v_account.balance, 'cost', v_cost);
    end if;

    if v_account.balance < v_cost then
        return jsonb_build_object('status', 'insufficient_credits',
                                  'balance', v_account.balance, 'cost', v_cost);
    end if;

    update public.ai_credit_accounts
       set balance = balance - v_cost
     where id = v_account.id
    returning * into v_account;

    insert into public.ai_credit_ledger
        (account_id, parent_id, child_id, operation, kind, delta, balance_after, idempotency_key)
    values
        (v_account.id, target_parent, target_child, operation_name, 'reserve', -v_cost,
         v_account.balance, request_key);

    return jsonb_build_object('status', 'reserved', 'cost', v_cost, 'balance', v_account.balance);
end;
$$;

-- Makes a reservation final and records what it produced.
-- status: captured | released (too late, it was given back) | not_reserved
create or replace function public.capture_credits(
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
    v_account  public.ai_credit_accounts;
    v_reserve  public.ai_credit_ledger;
    v_previous public.ai_credit_ledger;
begin
    select * into v_account from public.ai_credit_accounts a
     where a.parent_id = target_parent for update;
    if not found then
        return jsonb_build_object('status', 'not_reserved');
    end if;

    select * into v_reserve from public.ai_credit_ledger l
     where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'reserve';
    if not found then
        return jsonb_build_object('status', 'not_reserved');
    end if;

    select * into v_previous from public.ai_credit_ledger l
     where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'capture';
    if found then
        return jsonb_build_object('status', 'captured', 'result_ref', v_previous.result_ref,
                                  'balance', v_account.balance);
    end if;

    if exists (select 1 from public.ai_credit_ledger l
                where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'release') then
        return jsonb_build_object('status', 'released', 'balance', v_account.balance);
    end if;

    insert into public.ai_credit_ledger
        (account_id, parent_id, child_id, operation, kind, delta, balance_after,
         idempotency_key, result_ref)
    values
        (v_account.id, target_parent, v_reserve.child_id, v_reserve.operation, 'capture', 0,
         v_account.balance, request_key, result_reference);

    return jsonb_build_object('status', 'captured', 'result_ref', result_reference,
                              'balance', v_account.balance);
end;
$$;

-- Gives a reservation back: the model call failed, its output was invalid or
-- unsafe, or there were too few questions. A captured reservation stays
-- captured.
-- status: released | captured (nothing given back) | not_reserved
create or replace function public.release_credits(
    target_parent  uuid,
    request_key    text,
    release_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_account public.ai_credit_accounts;
    v_reserve public.ai_credit_ledger;
begin
    select * into v_account from public.ai_credit_accounts a
     where a.parent_id = target_parent for update;
    if not found then
        return jsonb_build_object('status', 'not_reserved');
    end if;

    select * into v_reserve from public.ai_credit_ledger l
     where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'reserve';
    if not found then
        return jsonb_build_object('status', 'not_reserved');
    end if;

    if exists (select 1 from public.ai_credit_ledger l
                where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'capture') then
        return jsonb_build_object('status', 'captured', 'balance', v_account.balance);
    end if;

    if exists (select 1 from public.ai_credit_ledger l
                where l.account_id = v_account.id and l.idempotency_key = request_key and l.kind = 'release') then
        return jsonb_build_object('status', 'released', 'balance', v_account.balance);
    end if;

    update public.ai_credit_accounts
       set balance = balance - v_reserve.delta
     where id = v_account.id
    returning * into v_account;

    insert into public.ai_credit_ledger
        (account_id, parent_id, child_id, operation, kind, delta, balance_after,
         idempotency_key, reason)
    values
        (v_account.id, target_parent, v_reserve.child_id, v_reserve.operation, 'release',
         -v_reserve.delta, v_account.balance, request_key, release_reason);

    return jsonb_build_object('status', 'released', 'balance', v_account.balance);
end;
$$;

-- ============================================================================
--  Free quotas
-- ============================================================================

-- Uses one unit of a free allowance.
-- status: consumed | free_quota_reached | no_quota (the plan has no quota for
-- this operation — it is either unlimited or charged in credits) |
-- released (replay of a key whose use was given back) | not_your_child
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

    -- One counter per family at a time, so two requests cannot both take the
    -- last unit.
    perform 1 from public.parents p where p.id = target_parent for update;

    select * into v_previous from public.free_quota_usage u
     where u.parent_id = target_parent and u.idempotency_key = request_key;
    if found then
        return jsonb_build_object(
            'status', case when v_previous.released_at is null then 'consumed' else 'released' end,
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

-- Gives a unit back when the work it paid for failed.
-- status: released | not_found
create or replace function public.release_free_quota(
    target_parent uuid,
    request_key   text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    update public.free_quota_usage
       set released_at = now()
     where parent_id = target_parent
       and idempotency_key = request_key
       and released_at is null;
    if found then
        return jsonb_build_object('status', 'released');
    end if;
    if exists (select 1 from public.free_quota_usage u
                where u.parent_id = target_parent and u.idempotency_key = request_key) then
        return jsonb_build_object('status', 'released');
    end if;
    return jsonb_build_object('status', 'not_found');
end;
$$;

-- What is left of a free allowance, without using any. For the app's
-- "٢ من ٣ هذا الأسبوع" line. status: quota | no_quota
create or replace function public.free_quota_status(
    target_parent         uuid,
    target_child          uuid,
    operation_name        text,
    backend_accepts_local boolean default true
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
    v_plan   text;
    v_quota  public.plan_quotas;
    v_used   integer;
    v_oldest timestamptz;
begin
    v_plan := public.effective_plan(target_parent, backend_accepts_local);
    select * into v_quota from public.plan_quotas q
     where q.plan = v_plan and q.operation = operation_name;
    if not found then
        return jsonb_build_object('status', 'no_quota', 'plan', v_plan);
    end if;

    select count(*), min(u.created_at) into v_used, v_oldest
      from public.free_quota_usage u
     where u.parent_id = target_parent
       and u.operation = operation_name
       and u.released_at is null
       and u.created_at > now() - make_interval(days => v_quota.window_days)
       and (v_quota.scope = 'account' or u.child_id = target_child);

    return jsonb_build_object(
        'status', 'quota',
        'scope', v_quota.scope, 'window_days', v_quota.window_days,
        'used', v_used, 'allowance', v_quota.allowance,
        'remaining', greatest(v_quota.allowance - v_used, 0),
        'resets_at', case when v_used >= v_quota.allowance
                          then v_oldest + make_interval(days => v_quota.window_days) end);
end;
$$;

-- ============================================================================
--  Access
-- ============================================================================

alter table public.subscriptions       enable row level security;
alter table public.subscription_events enable row level security;
alter table public.ai_credit_accounts  enable row level security;
alter table public.ai_credit_ledger    enable row level security;
alter table public.ai_usage_logs       enable row level security;
alter table public.free_quota_usage    enable row level security;

-- A parent reads their own rows. subscription_events and ai_usage_logs have
-- no policy at all: they are back-office records, and the same login is in
-- a child's hands for most of the day.
create policy "subscriptions read own"
    on public.subscriptions for select to authenticated using (parent_id = auth.uid());
create policy "credit accounts read own"
    on public.ai_credit_accounts for select to authenticated using (parent_id = auth.uid());
create policy "credit ledger read own"
    on public.ai_credit_ledger for select to authenticated using (parent_id = auth.uid());
create policy "free quota usage read own"
    on public.free_quota_usage for select to authenticated using (parent_id = auth.uid());

revoke all on public.subscriptions, public.subscription_events, public.ai_credit_accounts,
              public.ai_credit_ledger, public.ai_usage_logs, public.free_quota_usage
    from public, anon, authenticated, service_role;

grant select on public.subscriptions, public.ai_credit_accounts,
                public.ai_credit_ledger, public.free_quota_usage
    to authenticated;

-- The service role writes subscriptions (after verifying Apple's signature),
-- notifications and usage logs directly. Balances, the ledger and quota use
-- change only through the functions above, so it reads those and nothing more.
grant select, insert, update on public.subscriptions, public.subscription_events to service_role;
grant select, insert on public.ai_usage_logs to service_role;
grant select on public.ai_credit_accounts, public.ai_credit_ledger, public.free_quota_usage
    to service_role;

-- Functions: service role only. Supabase grants EXECUTE on new functions to
-- anon and authenticated by default, and Postgres to PUBLIC, so each is
-- revoked by name.
do $$
declare
    fn regprocedure;
begin
    foreach fn in array array[
        'public.local_subscriptions_accepted()',
        'public.subscription_counts(text, boolean)',
        'public.effective_subscription(uuid, boolean)',
        'public.effective_plan(uuid, boolean)',
        'public.max_active_children(uuid, boolean)',
        'public.child_is_active(uuid, boolean)',
        'public.ensure_credit_account(uuid)',
        'public.ensure_period_grant(uuid, boolean)',
        'public.reserve_credits(uuid, uuid, text, text, boolean)',
        'public.capture_credits(uuid, text, text)',
        'public.release_credits(uuid, text, text)',
        'public.consume_free_quota(uuid, uuid, text, text, boolean)',
        'public.release_free_quota(uuid, text)',
        'public.free_quota_status(uuid, uuid, text, boolean)'
    ]::regprocedure[]
    loop
        execute format('revoke all on function %s from public, anon, authenticated', fn);
        execute format('grant execute on function %s to service_role', fn);
    end loop;
end
$$;

revoke all on function public.ai_credit_ledger_immutable() from public, anon, authenticated;
