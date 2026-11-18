-- ============================================================================
--  Anees — stale credit reservations, and the order of App Store events
-- ============================================================================
--  1. A reservation is normally captured or released within seconds of being
--     taken. If the backend dies in between — a crash, a deploy, a lost
--     connection after the model answered — it stays "pending" and the family
--     never gets those credits back. The same can happen to a free-quota use.
--
--     release_stale_reservations gives back anything pending for longer than
--     billing_settings.stale_reservation_minutes (default 10). It runs:
--       • for one family, inside ensure_credit_account — so on that family's
--         next reservation, credits read or subscription change, under the
--         same account lock as the reservation itself; no scheduler needed
--       • for every family, when called with no parent (for a future cron)
--
--     Safe because nothing legitimate runs that long: a model call times out
--     at 30 s with at most three attempts, and a story makes two calls. The
--     setting cannot go below 2 minutes. If a capture does arrive after its
--     reservation was released, capture_credits answers `released` and the
--     family keeps the credits — the error falls on our side, never theirs.
--
--  2. subscriptions.last_signed_at: Apple's signedDate of the newest event
--     applied to the row. The backend skips an event signed earlier — App
--     Store Server Notifications can arrive out of order, and an old
--     DID_RENEW must not undo a newer EXPIRED or REFUND.
-- ============================================================================

create table public.billing_settings (
    key         text        primary key check (key ~ '^[a-z_]+$'),
    int_value   integer     not null,
    description text,
    updated_at  timestamptz not null default now(),
    constraint billing_settings_stale_minimum
        check (key <> 'stale_reservation_minutes' or int_value >= 2)
);

create trigger billing_settings_set_updated_at before update on public.billing_settings
    for each row execute function public.set_updated_at();

insert into public.billing_settings (key, int_value, description) values
    ('stale_reservation_minutes', 10,
     'Pending credit reservations and free-quota uses older than this are given back.');

alter table public.billing_settings enable row level security;
create policy "billing settings readable when signed in"
    on public.billing_settings for select to authenticated using (true);
revoke all on public.billing_settings from public, anon, authenticated;
grant select on public.billing_settings to authenticated;
grant select, insert, update, delete on public.billing_settings to service_role;

alter table public.subscriptions add column last_signed_at timestamptz;

-- ----------------------------------------------------------------------------
--  release_stale_reservations
-- ----------------------------------------------------------------------------
--  Returns {credits_released, credits_returned, quota_released}.

create or replace function public.release_stale_reservations(target_parent uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    v_minutes  integer;
    v_cutoff   timestamptz;
    v_reserve  public.ai_credit_ledger;
    v_balance  integer;
    v_count    integer := 0;
    v_returned integer := 0;
    v_quota    integer;
begin
    select int_value into v_minutes
      from public.billing_settings where key = 'stale_reservation_minutes';
    v_cutoff := now() - make_interval(mins => greatest(coalesce(v_minutes, 10), 2));

    for v_reserve in
        select r.* from public.ai_credit_ledger r
         where r.kind = 'reserve'
           and r.created_at < v_cutoff
           and (target_parent is null or r.parent_id = target_parent)
           and not exists (select 1 from public.ai_credit_ledger o
                            where o.account_id = r.account_id
                              and o.idempotency_key = r.idempotency_key
                              and o.kind in ('capture', 'release'))
         order by r.account_id, r.id
    loop
        -- The account lock, then a second look: a capture may have landed
        -- between the scan and the lock.
        select balance into v_balance from public.ai_credit_accounts
         where id = v_reserve.account_id for update;
        continue when exists (select 1 from public.ai_credit_ledger o
                               where o.account_id = v_reserve.account_id
                                 and o.idempotency_key = v_reserve.idempotency_key
                                 and o.kind in ('capture', 'release'));

        update public.ai_credit_accounts
           set balance = balance - v_reserve.delta
         where id = v_reserve.account_id
        returning balance into v_balance;

        insert into public.ai_credit_ledger
            (account_id, parent_id, child_id, operation, kind, delta, balance_after,
             idempotency_key, reason)
        values
            (v_reserve.account_id, v_reserve.parent_id, v_reserve.child_id, v_reserve.operation,
             'release', -v_reserve.delta, v_balance, v_reserve.idempotency_key, 'stale');

        v_count    := v_count + 1;
        v_returned := v_returned - v_reserve.delta;
    end loop;

    update public.free_quota_usage
       set released_at = now()
     where completed_at is null
       and released_at is null
       and created_at < v_cutoff
       and (target_parent is null or parent_id = target_parent);
    get diagnostics v_quota = row_count;

    return jsonb_build_object('credits_released', v_count,
                              'credits_returned', v_returned,
                              'quota_released', v_quota);
end;
$$;

-- Same contract as in 0008, plus: stale reservations for this family are given
-- back while its account is locked.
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

    perform 1 from public.ai_credit_accounts where parent_id = target_parent for update;
    perform public.release_stale_reservations(target_parent);

    select * into v_account
      from public.ai_credit_accounts
     where parent_id = target_parent
       for update;
    return v_account;
end;
$$;

do $$
declare
    fn regprocedure;
begin
    foreach fn in array array[
        'public.release_stale_reservations(uuid)',
        'public.ensure_credit_account(uuid)'
    ]::regprocedure[]
    loop
        execute format('revoke all on function %s from public, anon, authenticated', fn);
        execute format('grant execute on function %s to service_role', fn);
    end loop;
end
$$;
