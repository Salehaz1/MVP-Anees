#!/usr/bin/env bash
#
# Wipes the LOCAL database and rebuilds it: re-applies every migration in
# supabase/migrations, then the seeds (supabase/seed, then supabase/seed-local
# with the سارة test account and sample data).
#
#   ./scripts/db-reset.sh
#
# Local only, by construction: `supabase db reset` without --linked or
# --db-url targets the Docker stack on this Mac, and this script passes
# neither and accepts no arguments. It cannot reach the cloud project.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [ "$#" -ne 0 ]; then
    echo "db-reset.sh takes no arguments — it only ever resets the local database."
    exit 1
fi

if ! supabase status >/dev/null 2>&1; then
    echo "Local Supabase is not running. Start it first: ./scripts/db-up.sh"
    exit 1
fi

supabase db reset

# The backend caches nothing from the database across requests, but a signed-in
# app holds tokens for users that no longer exist after a reset. Sign out and in
# again as sara@anees.test.
echo
echo "Local database reset: migrations and seed re-applied."
echo "If the app was signed in, sign out and back in (the old session's user was wiped)."
