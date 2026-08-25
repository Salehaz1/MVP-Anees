#!/usr/bin/env bash
#
# Starts everything the app needs to run locally.
#
# The app talks to http://127.0.0.1:8000 unless API_HOST says otherwise, so with
# nothing listening there every AI feature fails as "تعذّر الاتصال" — which reads
# as a network problem and is actually a stopped server.
#
#   ./scripts/dev.sh          start the backend
#   ./scripts/dev.sh --ml     also load the pronunciation and handwriting models
#   ./scripts/dev.sh --stop   stop it
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT/backend"

LOG=/tmp/anees-backend.log
PORT=8000

if [ "${1:-}" = "--stop" ]; then
    pkill -f "uvicorn app.main:app" && echo "stopped." || echo "not running."
    exit 0
fi

if [ ! -x .venv/bin/python ]; then
    echo "No virtualenv. Create it first:"
    echo "  cd backend && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt"
    exit 1
fi

if [ ! -f .env ]; then
    echo "No backend/.env. Copy .env.example and fill in the keys."
    exit 1
fi

if lsof -ti ":$PORT" >/dev/null 2>&1; then
    echo "Something is already listening on $PORT."
    echo "Stop it with: ./scripts/dev.sh --stop"
    exit 1
fi

# Both models are off by default: loading them pulls ~360 MB and ~10 MB and adds
# seconds to startup, which most work does not need.
extra=""
if [ "${1:-}" = "--ml" ]; then
    extra="PRONUNCIATION_MODEL_ENABLED=true HANDWRITING_MODEL_ENABLED=true"
    echo "Loading the ML models — first run downloads ~360 MB."
fi

echo "Starting the backend on :$PORT..."
env $extra nohup .venv/bin/python -m uvicorn app.main:app \
    --host 0.0.0.0 --port "$PORT" > "$LOG" 2>&1 &

for _ in $(seq 1 40); do
    if curl -s -m 2 "http://127.0.0.1:$PORT/api/v1/health" >/dev/null 2>&1; then
        break
    fi
    sleep 1
done

if ! curl -s -m 3 "http://127.0.0.1:$PORT/api/v1/health" >/dev/null 2>&1; then
    echo "Failed to start. Last lines of $LOG:"
    tail -20 "$LOG"
    exit 1
fi

echo
curl -s -m 15 "http://127.0.0.1:$PORT/api/v1/ready" \
    | python3 -m json.tool 2>/dev/null || true
echo
echo "Logs:  tail -f $LOG"
echo "Stop:  ./scripts/dev.sh --stop"
