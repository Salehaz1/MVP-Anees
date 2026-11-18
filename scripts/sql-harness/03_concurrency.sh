# Two sessions at once — what the single-session SQL tests cannot show.
#
# Sourced by scripts/verify-sql.sh after 02_billing_tests.sql, which created
# the parent used here (0f..09). Uses that script's `run`.
#
#   1. Two reservations race for the last credits: exactly one wins, the
#      balance never goes below zero.
#   2. The same idempotency key sent twice at once: charged once.
#   3. Two children added at once to a family with one free slot: one is
#      active, the other is created paused.
#
# Session A takes the family's lock and holds it; session B starts while A is
# still open. Without the row locks in reserve_credits and the children
# trigger, B would read the old balance / count and both would succeed.

CC="0f000000-0000-4000-8000-000000000009"

echo ""
echo "Verifying concurrent reservations and child inserts..."

fail() { echo "  FAIL  $1"; exit 1; }
value() { run -qtA -c "$1"; }

# A Plus trial (80 credits), 70 of them spent: room for exactly one story.
run -q >/dev/null <<SQL
select apply_subscription_state('$CC', 'cc-orig', 'cc-orig:1', 'com.anees.plus.monthly',
    'active', 'production', now() - interval '1 day', now() - interval '1 day',
    now() + interval '6 days', null, true);
select reserve_credits('$CC', null, 'story_generation', 'cc-pre-' || i) from generate_series(1, 7) as i;
SQL

[ "$(value "select balance from ai_credit_accounts where parent_id = '$CC'")" = "10" ] \
    || fail "setup: expected a balance of 10"

# -- 1. Two keys, one story's worth of credits ---------------------------------
run -q -c "begin;
           select reserve_credits('$CC', null, 'story_generation', 'cc-a');
           select pg_sleep(1.5);
           commit;" >/dev/null &
session_a=$!
sleep 0.4
status_b="$(value "select reserve_credits('$CC', null, 'story_generation', 'cc-b') ->> 'status'")"
wait "$session_a"

[ "$status_b" = "insufficient_credits" ] \
    || fail "the second concurrent reservation should be refused, got: $status_b"
[ "$(value "select balance from ai_credit_accounts where parent_id = '$CC'")" = "0" ] \
    || fail "the balance should be 0 after one of two racing reservations"
[ "$(value "select count(*) from ai_credit_ledger where parent_id = '$CC' and kind = 'reserve' and idempotency_key in ('cc-a', 'cc-b')")" = "1" ] \
    || fail "exactly one of the racing reservations should be recorded"
echo "  pass  two racing reservations for the last credits: one wins, the balance stays at 0"

# -- 2. One key, sent twice at once ---------------------------------------------
value "select release_credits('$CC', 'cc-a')" >/dev/null
run -q -c "begin;
           select reserve_credits('$CC', null, 'story_generation', 'cc-same');
           select pg_sleep(1.5);
           commit;" >/dev/null &
session_a=$!
sleep 0.4
status_b="$(value "select reserve_credits('$CC', null, 'story_generation', 'cc-same') ->> 'status'")"
wait "$session_a"

[ "$status_b" = "in_progress" ] \
    || fail "a concurrent replay of the same key should see the first reservation, got: $status_b"
[ "$(value "select count(*) from ai_credit_ledger where parent_id = '$CC' and idempotency_key = 'cc-same'")" = "1" ] \
    || fail "the same key should be reserved once"
[ "$(value "select balance from ai_credit_accounts where parent_id = '$CC'")" = "0" ] \
    || fail "the same key should be charged once"
echo "  pass  the same idempotency key sent twice at once is charged once"

# -- 3. Two children for the last slot ------------------------------------------
value "insert into children (parent_id, name, age) values ('$CC', 'الأول', 7)" >/dev/null
run -q -c "begin;
           insert into children (parent_id, name, age) values ('$CC', 'الثاني', 7);
           select pg_sleep(1.5);
           commit;" >/dev/null &
session_a=$!
sleep 0.4
value "insert into children (parent_id, name, age) values ('$CC', 'الثالث', 7)" >/dev/null
wait "$session_a"

[ "$(value "select count(*) from children where parent_id = '$CC' and paused_at is null")" = "2" ] \
    || fail "Plus allows 2 active children; concurrent inserts went over the limit"
[ "$(value "select count(*) from children where parent_id = '$CC' and paused_at is not null")" = "1" ] \
    || fail "the child that lost the race should be created paused"
echo "  pass  two children added at once for the last slot: one active, one paused"

echo ""
echo "PASS — concurrency checks passed."
