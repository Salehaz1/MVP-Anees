#!/usr/bin/env bash
#
# Applies the Supabase migrations to a throwaway local Postgres and asserts that
# Row Level Security actually holds.
#
# Why: the migrations cannot be applied to the real project from here — DDL needs
# the database password, which stays with the team. Shipping unverified SQL means
# they find the errors. This runs the real migration files against a real
# Postgres with a stubbed `auth` schema, then proves the security boundary:
# a parent reaches their own children and nothing else.
#
# Requires: brew install postgresql@16
# Usage:    ./scripts/verify-sql.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PG_BIN="/opt/homebrew/opt/postgresql@16/bin"
PORT=55432
# Kept short: the Unix socket path has a 103-byte limit, which a temp dir blows.
SOCKET_DIR="/tmp/anees-pg"
PGDATA="$(mktemp -d)/data"

export PATH="$PG_BIN:$PATH"
export LC_ALL=en_US.UTF-8
export LANG=en_US.UTF-8

if ! command -v initdb >/dev/null; then
    echo "PostgreSQL not found. Install it with:  brew install postgresql@16"
    exit 1
fi

cleanup() {
    pg_ctl -D "$PGDATA" stop -m immediate >/dev/null 2>&1 || true
    rm -rf "$PGDATA" "$SOCKET_DIR"
}
trap cleanup EXIT

mkdir -p "$SOCKET_DIR"
initdb -D "$PGDATA" -U postgres --locale=en_US.UTF-8 -E UTF-8 >/dev/null
pg_ctl -D "$PGDATA" -o "-p $PORT -k $SOCKET_DIR" -l "$PGDATA/server.log" start >/dev/null

run() { psql -h "$SOCKET_DIR" -p "$PORT" -U postgres -d anees_test -v ON_ERROR_STOP=1 "$@"; }

psql -h "$SOCKET_DIR" -p "$PORT" -U postgres -q -c "create database anees_test;" >/dev/null

echo "Applying migrations..."
for file in \
    "$REPO_ROOT/scripts/sql-harness/00_supabase_stub.sql" \
    "$REPO_ROOT/supabase/migrations/"*.sql \
    "$REPO_ROOT/supabase/seed/"*.sql
do
    printf '  %s\n' "$(basename "$file")"
    run -q -f "$file" 2>&1 | grep -vE 'NOTICE:.*(already exists|skipping)' || true
done

echo ""
echo "Verifying RLS, constraints, and triggers..."
run -f "$REPO_ROOT/scripts/sql-harness/01_rls_tests.sql" 2>&1 \
    | grep -E 'NOTICE|ERROR|PASS|FAIL' \
    | sed -E 's|psql:[^ ]*: ||; s|^NOTICE:  |  |'

echo ""
echo "Verifying subscriptions, credits, and active children..."
run -f "$REPO_ROOT/scripts/sql-harness/02_billing_tests.sql" 2>&1 \
    | grep -E 'NOTICE|ERROR|PASS|FAIL' \
    | sed -E 's|psql:[^ ]*: ||; s|^NOTICE:  |  |'

echo ""
echo "Verifying account deletion..."
run -f "$REPO_ROOT/scripts/sql-harness/04_account_deletion.sql" 2>&1 \
    | grep -E 'NOTICE|ERROR|PASS|FAIL' \
    | sed -E 's|psql:[^ ]*: ||; s|^NOTICE:  |  |'

# Needs two sessions at once, so it is a shell script rather than SQL.
source "$REPO_ROOT/scripts/sql-harness/03_concurrency.sh"
