#!/usr/bin/env bash
#
# Flips APP_ENV for the backend and the iOS Debug build together.
#
#   ./scripts/use-env.sh local    # the Supabase stack on this Mac
#   ./scripts/use-env.sh cloud    # the cloud project (backend/.env, Secrets.xcconfig)
#
# It edits one line in each of backend/.env.local and ios/Config/Local.xcconfig.
# Editing those lines by hand does exactly the same thing. Cloud configuration
# is never modified. Release builds always use the cloud regardless.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

target="${1:-}"
if [ "$target" != "local" ] && [ "$target" != "cloud" ]; then
    echo "Usage: ./scripts/use-env.sh local|cloud"
    exit 1
fi

for file in backend/.env.local ios/Config/Local.xcconfig; do
    if [ ! -f "$file" ]; then
        echo "$file does not exist yet. Run ./scripts/db-up.sh once to create it."
        exit 1
    fi
done

# BSD sed (macOS) needs the empty -i argument.
sed -i '' -E 's/^APP_ENV=.*/APP_ENV='"$target"'/' backend/.env.local
sed -i '' -E 's/^APP_ENV[[:space:]]*=.*/APP_ENV = '"$target"'/' ios/Config/Local.xcconfig

echo "APP_ENV=$target for the backend and iOS Debug builds."
echo "Restart the API:  ./scripts/dev.sh --stop && ./scripts/dev.sh --ml"
echo "Rebuild the app in Xcode (the value is baked in at build time)."
