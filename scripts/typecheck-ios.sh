#!/usr/bin/env bash
#
# Typechecks the SwiftUI sources without full Xcode.
#
# Why this exists: Anees is developed in VS Code, where `xcodebuild` is not
# available (Command Line Tools only). `swiftc -typecheck` against the macOS SDK
# still catches syntax errors, type errors, and bad API usage across the whole
# app — everything except iOS-only APIs and `#Preview`.
#
# `#Preview` is stripped before typechecking: the macro is implemented by a
# plugin that ships inside Xcode.app, so CLT cannot expand it. Previews are
# verified in Xcode, not here.
#
# Usage: ./scripts/typecheck-ios.sh
set -euo pipefail

# Resolving the SDK.
#
# `xcrun` refuses to run when xcode-select points at an Xcode.app whose licence
# has not been accepted — which is what happens the moment Xcode is installed,
# and it broke these scripts without a line of their own changing. The Command
# Line Tools SDK is still on disk and still compiles this code, so fall back to
# it rather than making a verification suite depend on a licence prompt.
resolve_swiftc() {
    # `swiftc` on PATH shims through xcode-select, so it inherits the same
    # licence refusal as xcrun. The Command Line Tools compiler is a real binary
    # at a fixed path and is what these scripts were always using before Xcode
    # was installed.
    local clt="/Library/Developer/CommandLineTools/usr/bin/swiftc"
    if [ -x "$clt" ]; then
        printf '%s' "$clt"
        return 0
    fi
    if command -v swiftc >/dev/null 2>&1; then
        command -v swiftc
        return 0
    fi
    echo "No Swift compiler found." >&2
    return 1
}

resolve_sdk() {
    local sdk
    if sdk="$(xcrun --show-sdk-path --sdk macosx 2>/dev/null)" && [ -d "$sdk" ]; then
        printf '%s' "$sdk"
        return 0
    fi
    local fallback="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
    if [ -d "$fallback" ]; then
        printf '%s' "$fallback"
        return 0
    fi
    echo "No macOS SDK found. Install Command Line Tools: xcode-select --install" >&2
    return 1
}


REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$REPO_ROOT/ios/Anees"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

SDK_PATH="$(resolve_sdk)" || exit 1

# Copy sources, stripping #Preview blocks. The awk pass tracks brace depth so it
# removes the whole macro body, not just its opening line.
file_count=0
while IFS= read -r -d '' source_file; do
    relative_path="${source_file#"$SOURCE_DIR"/}"
    destination="$WORK_DIR/${relative_path//\//_}"
    awk '
        /^#Preview/ { in_preview = 1; depth = 0 }
        in_preview {
            n = gsub(/\{/, "{"); depth += n
            n = gsub(/\}/, "}"); depth -= n
            if (depth <= 0 && /\}/) { in_preview = 0 }
            next
        }
        { print }
    ' "$source_file" > "$destination"
    file_count=$((file_count + 1))
done < <(find "$SOURCE_DIR" -name '*.swift' -print0)

echo "Typechecking $file_count Swift file(s) against the macOS SDK..."

SWIFTC="$(resolve_swiftc)" || exit 1

if "$SWIFTC" -typecheck -sdk "$SDK_PATH" "$WORK_DIR"/*.swift; then
    echo "PASS — no type errors."
    echo "Note: iOS-only APIs and #Preview bodies are not covered. Verify those in Xcode."
else
    echo "FAIL — see errors above."
    exit 1
fi
