#!/usr/bin/env bash
#
# Builds the API image and proves it actually serves.
#
# This exists because three deployment bugs were found by running the container
# and none of them by reading the code:
#
#   1. the app could not import without numpy, which was in the ML extras
#   2. the datasets were not in the image, so two features returned 503
#   3. BM25 — the default retrieval mode — imported pandas, also an ML extra
#
# Each failed silently in the sense that matters: the service started, answered
# /health, and was broken.
#
# Requires a container runtime. Skips cleanly without one so verify-all.sh can
# call it anywhere.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

IMAGE="anees-api:verify"
NAME="anees-verify"
PORT=8099

if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
    echo "No container runtime available — skipped."
    echo "  (brew install colima docker && colima start)"
    exit 0
fi

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup

echo "Building..."
if ! docker build -q -f backend/Dockerfile -t "$IMAGE" . >/dev/null; then
    echo "FAIL — image did not build."
    exit 1
fi

size="$(docker images "$IMAGE" --format '{{.Size}}')"
echo "  image: $size"

# A throwaway environment. The real .env is not required — what is verified is
# that the service boots and serves, not that it can reach a live project.
docker run -d --name "$NAME" -p "$PORT:8000" \
    -e SUPABASE_ANON_KEY=verify \
    -e SUPABASE_SERVICE_ROLE_KEY=verify \
    "$IMAGE" >/dev/null

failures=0
check() {
    local label="$1" expected="$2" url="$3"
    local code
    code="$(curl -s -m 10 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null)"
    if [ "$code" = "$expected" ]; then
        printf '  ok   %-38s HTTP %s\n' "$label" "$code"
    else
        printf '  FAIL %-38s HTTP %s (expected %s)\n' "$label" "$code" "$expected"
        failures=$((failures + 1))
    fi
}

# Waits for the startup line rather than for /health.
#
# Both the retriever and the word bank load during lifespan, and their log lines
# are what the checks below read. Polling /health can win the race against the
# log being flushed, which made this script report a working container as broken.
# Waits for the startup line, and *fails* rather than proceeding on timeout.
#
# The first version silently gave up after its wait and ran the checks anyway.
# Under load — the full suite also spins up Postgres — startup crossed the
# deadline and the word-bank check failed, because that line is written last.
# The result was a failure that did not reproduce in isolation, which is worse
# than a slow check.
# Logs are captured to a variable and matched there, never piped into `grep -q`.
#
# Under `set -o pipefail`, `docker logs | grep -q PATTERN` is a race: grep exits
# as soon as it matches, SIGPIPEs docker, and pipefail then reports the whole
# pipeline as failed — but only when docker had not already finished writing.
# That produced a check which passed standalone and failed under load, blaming
# whichever line happened to be last.
logs() { docker logs "$NAME" 2>&1; }

echo "Waiting for startup..."
started=false
for _ in $(seq 1 120); do
    if [[ "$(logs)" == *"anees-api ready"* ]]; then
        started=true
        break
    fi
    if [ -z "$(docker ps --filter "name=$NAME" --filter "status=running" -q)" ]; then
        echo "FAIL — the container exited during startup:"
        logs | tail -15
        exit 1
    fi
    sleep 1
done

if [ "$started" != true ]; then
    echo "FAIL — the container did not finish starting within 120s:"
    logs | tail -15
    exit 1
fi

STARTUP_LOG="$(logs)"

echo "Checking..."
check "liveness"                    200 "http://127.0.0.1:$PORT/api/v1/health"
check "unauthenticated call refused" 401 "http://127.0.0.1:$PORT/api/v1/stories/topics"

# The three findings above, as regressions.
if [[ "$STARTUP_LOG" == *"story retriever ready"* ]]; then
    echo "  ok   story corpus loaded in the image"
else
    echo "  FAIL story corpus did not load — is datasets/ in the image?"
    failures=$((failures + 1))
fi

if [[ "$STARTUP_LOG" == *"word bank loaded"* ]]; then
    echo "  ok   word bank loaded in the image"
else
    echo "  FAIL word bank did not load"
    failures=$((failures + 1))
fi

# The curated questions are the source of truth for لعبة الكلمات. Left out of
# the image the game still runs, but silently on generated questions instead —
# the exact drift the curated bank exists to prevent, and invisible in logs
# unless something looks for it.
if [[ "$STARTUP_LOG" == *"curated questions loaded"* ]]; then
    echo "  ok   curated questions loaded in the image"
else
    echo "  FAIL curated questions did not load"
    failures=$((failures + 1))
fi

if [[ "$(docker exec "$NAME" id 2>/dev/null)" == *"uid=1000(anees)"* ]]; then
    echo "  ok   runs as a non-root user"
else
    echo "  FAIL container runs as root"
    failures=$((failures + 1))
fi

if docker run --rm --entrypoint sh "$IMAGE" -c 'test -f /srv/anees/.env' 2>/dev/null; then
    echo "  FAIL an .env file is baked into the image"
    failures=$((failures + 1))
else
    echo "  ok   no .env baked into the image"
fi

echo
if [ "$failures" -eq 0 ]; then
    echo "PASS — the image builds and serves."
    exit 0
fi
echo "FAIL — $failures check(s) failed."
exit 1
