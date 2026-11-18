#!/usr/bin/env bash
#
# Starts everything the app needs to run locally.
#
# The app talks to http://127.0.0.1:8000 unless API_HOST says otherwise, so with
# nothing listening there every AI feature fails as "تعذّر الاتصال" — which reads
# as a network problem and is actually a stopped server.
#
# 127.0.0.1 is correct for the **Simulator**, which shares the Mac's network
# stack — verified by loading the health endpoint in Simulator Safari. A
# physical device does not, and needs API_HOST set to the Mac's LAN address.
#
#   ./scripts/dev.sh            start the backend
#   ./scripts/dev.sh --ml       also load the pronunciation and handwriting models
#   ./scripts/dev.sh --ensure   start only if it is not already serving
#   ./scripts/dev.sh --stop     stop it
#
# `--ensure` is the idempotent form, safe to call on every app launch. It is
# wired into the Xcode scheme's pre-action (ios/project.yml) so running the app
# from Xcode cannot silently start it against a dead backend.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT/backend"

LOG=/tmp/anees-backend.log
PORT=8000
HEALTH="http://127.0.0.1:$PORT/api/v1/health"
READY="http://127.0.0.1:$PORT/api/v1/ready"

# Each flag is checked independently. This used to test only $1, so
# `--ensure --ml` silently dropped the models and the pronunciation and
# handwriting activities came back "disabled" with no indication why.
want_ml=false
ensure=false
stop=false
for arg in "$@"; do
    case "$arg" in
        --ml)     want_ml=true ;;
        --ensure) ensure=true ;;
        --stop)   stop=true ;;
        -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $arg"; exit 1 ;;
    esac
done

if [ "$stop" = true ]; then
    if ! pkill -f "uvicorn app.main:app"; then
        echo "not running."
        exit 0
    fi
    # uvicorn returns from pkill long before it releases the port, so
    # `dev.sh --stop && dev.sh --ml` used to fail with "Something is already
    # listening on 8000" — a stop that reports success and then blocks the
    # restart is worse than one that is slow.
    for _ in $(seq 1 20); do
        lsof -ti ":$PORT" >/dev/null 2>&1 || break
        sleep 0.5
    done
    if lsof -ti ":$PORT" >/dev/null 2>&1; then
        echo "stopped, but something still holds :$PORT."
        exit 1
    fi
    echo "stopped."
    exit 0
fi

serving() { curl -s -m 2 "$HEALTH" >/dev/null 2>&1; }

# Reports which optional models the running server actually loaded, so a
# request for --ml against an already-running server without them is visible
# rather than surfacing later as an activity that will not open.
models_loaded() {
    curl -s -m 10 "$READY" 2>/dev/null \
        | grep -q '"pronunciation_model": *"ok"'
}

if [ "$ensure" = true ] && serving; then
    if [ "$want_ml" = true ] && ! models_loaded; then
        echo "Backend already running, but WITHOUT the ML models."
        echo "Pronunciation and handwriting will not work. To load them:"
        echo "  ./scripts/dev.sh --stop && ./scripts/dev.sh --ml"
        exit 0
    fi
    echo "Backend already serving on :$PORT."
    exit 0
fi

if [ ! -x .venv/bin/python ]; then
    echo "No virtualenv. Create it first:"
    echo "  cd backend && python3 -m venv .venv && .venv/bin/pip install -r requirements.txt"
    exit 1
fi

if [ ! -f .env ] && [ ! -f .env.local ]; then
    echo "No backend/.env or backend/.env.local."
    echo "  Local database:  ./scripts/db-up.sh   (writes backend/.env.local)"
    echo "  Cloud database:  cp backend/.env.example backend/.env and fill in the keys"
    exit 1
fi

# Which database the server is about to use — the same resolution as
# app/core/config.py: environment, then .env.local, then .env, else cloud.
app_env="${APP_ENV:-}"
for file in .env.local .env; do
    if [ -z "$app_env" ] && [ -f "$file" ]; then
        app_env="$(sed -nE 's/^[[:space:]]*APP_ENV[[:space:]]*=[[:space:]]*([A-Za-z]+).*/\1/p' "$file" | tail -1)"
    fi
done
app_env="${app_env:-cloud}"
if [ "$app_env" = "local" ] && ! curl -s -m 2 http://127.0.0.1:54321/auth/v1/health >/dev/null 2>&1; then
    echo "APP_ENV=local but local Supabase is not answering on :54321."
    echo "Start it first: ./scripts/db-up.sh"
    exit 1
fi

# Something on the port that does not answer /health is not our server. Killing
# it blindly would be worse than refusing.
if lsof -ti ":$PORT" >/dev/null 2>&1; then
    echo "Something is already listening on $PORT but not answering $HEALTH."
    echo "Stop it with: ./scripts/dev.sh --stop"
    exit 1
fi

# Both models are off by default: loading them pulls ~360 MB and ~10 MB and adds
# seconds to startup, which most work does not need.
extra=""
if [ "$want_ml" = true ]; then
    extra="PRONUNCIATION_MODEL_ENABLED=true HANDWRITING_MODEL_ENABLED=true"
    echo "Loading the ML models — first run downloads ~360 MB."
fi

echo "Starting the backend on :$PORT (APP_ENV=$app_env)..."
env $extra nohup .venv/bin/python -m uvicorn app.main:app \
    --host 0.0.0.0 --port "$PORT" > "$LOG" 2>&1 &
server_pid=$!

# The models load before the server answers: importing Keras on torch and
# loading wav2vec2 took ~70 s, measured. A 40 s wait reported "Failed to start"
# while the server was still coming up — and then came up anyway, so the
# message was wrong both ways. Wait as long as the models need, and stop early
# only if the process actually died.
wait_seconds=40
[ "$want_ml" = true ] && wait_seconds=240
for second in $(seq 1 "$wait_seconds"); do
    if serving; then
        break
    fi
    if ! kill -0 "$server_pid" 2>/dev/null; then
        break
    fi
    if [ "$want_ml" = true ] && [ $((second % 15)) -eq 0 ]; then
        echo "  still loading the models (${second}s)..."
    fi
    sleep 1
done

if ! serving; then
    if kill -0 "$server_pid" 2>/dev/null; then
        echo "Still starting after ${wait_seconds}s (it keeps going in the background)."
        echo "Watch it: tail -f $LOG"
    else
        echo "Failed to start. Last lines of $LOG:"
        tail -20 "$LOG"
    fi
    exit 1
fi

echo
curl -s -m 15 "$READY" | python3 -m json.tool 2>/dev/null || true
echo
echo "Logs:  tail -f $LOG"
echo "Stop:  ./scripts/dev.sh --stop"
