#!/usr/bin/env bash
#
# Stops the local Supabase stack. Data is kept — the Docker volumes survive, so
# the next ./scripts/db-up.sh comes back exactly where you left off.
#
#   ./scripts/db-down.sh
#
# To wipe the data instead, use ./scripts/db-reset.sh.
# The FastAPI backend is separate: ./scripts/dev.sh --stop
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if ! docker info >/dev/null 2>&1; then
    echo "Docker is not running, so neither is local Supabase."
    exit 0
fi

# Without --no-backup, `supabase stop` keeps the database volume.
supabase stop
echo "Stopped. Data kept; ./scripts/db-up.sh to start again."
