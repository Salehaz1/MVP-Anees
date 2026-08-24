#!/usr/bin/env bash
#
# Compiles the app's sources into an executable and runs assertions against them.
#
# Why this exists alongside the XCTest suites: neither XCTest nor Swift Testing
# ships with Xcode Command Line Tools, so ios/AneesTests/ cannot run until Xcode
# is installed. This covers the pure logic — locale formatting, validation rules,
# model invariants — which is where silent wrongness lives. It already caught
# `ar_SA` emitting U+066A (٪) where the mockups show `%`.
#
# It compiles the *same* sources as the app, so it cannot drift out of date the
# way a hand-maintained copy would. Excluded:
#   AneesApp.swift  — its @main conflicts with the probe's own entry point
#   #Preview blocks — expanded by a macro plugin that lives inside Xcode.app
#
# Usage: ./scripts/verify-logic.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$REPO_ROOT/ios/Anees"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

while IFS= read -r -d '' source_file; do
    [ "$(basename "$source_file")" = "AneesApp.swift" ] && continue
    relative_path="${source_file#"$SOURCE_DIR"/}"
    awk '
        /^#Preview/ { in_preview = 1; depth = 0 }
        in_preview {
            n = gsub(/\{/, "{"); depth += n
            n = gsub(/\}/, "}"); depth -= n
            if (depth <= 0 && /\}/) { in_preview = 0 }
            next
        }
        { print }
    ' "$source_file" > "$WORK_DIR/${relative_path//\//_}"
done < <(find "$SOURCE_DIR" -name '*.swift' -print0)

cp "$REPO_ROOT/scripts/logic-probe/main.swift" "$WORK_DIR/"

swiftc \
    -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
    -target arm64-apple-macos14.0 \
    "$WORK_DIR"/*.swift \
    -o "$WORK_DIR/probe" 2>&1 | grep -v "^$" || true

if [ ! -x "$WORK_DIR/probe" ]; then
    echo "FAIL — probe did not compile."
    exit 1
fi

"$WORK_DIR/probe"
