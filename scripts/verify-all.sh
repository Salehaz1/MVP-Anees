#!/usr/bin/env bash
#
# Runs every check the project has.
#
# Five suites, because they catch different classes of problem and no one of
# them subsumes another:
#
#   typecheck-ios      Swift compiles           (syntax, types, API misuse)
#   audit-ui           Swift follows its rules  (tokens, RTL, a11y, targets)
#   verify-logic       Swift behaves            (executed against real sources)
#   pytest             the backend behaves
#   verify-api-contract  the two agree on paths
#   verify-sql         the database enforces ownership
#   audit-security     no secrets committed, protections have tests
#   verify-container   the image builds and actually serves
#
# Usage: ./scripts/verify-all.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

failures=0

run() {
    local name="$1"; shift
    printf '\n\033[1m── %s ─────────────────────────────\033[0m\n' "$name"
    if "$@"; then
        return 0
    fi
    echo "FAILED: $name"
    failures=$((failures + 1))
}

run "Swift typecheck"  ./scripts/typecheck-ios.sh
run "UI audit"         python3 scripts/audit-ui.py --strict
run "Swift logic"      ./scripts/verify-logic.sh
run "Backend tests"    backend/.venv/bin/python -m pytest -q --rootdir=backend -c backend/pytest.ini backend/tests
run "API contract"     backend/.venv/bin/python scripts/verify-api-contract.py
run "SQL and RLS"      ./scripts/verify-sql.sh
run "Security audit"   python3 scripts/audit-security.py --strict
run "Container"        ./scripts/verify-container.sh

printf '\n\033[1m─────────────────────────────────────\033[0m\n'
if [ "$failures" -eq 0 ]; then
    echo "PASS — all suites green."
    exit 0
fi
echo "FAIL — $failures suite(s) failed."
exit 1
