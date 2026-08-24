#!/usr/bin/env bash
#
# Runs the Arabic locale checks as a standalone executable.
#
# The XCTest suite in ios/AneesTests/ is the real test suite, but neither XCTest
# nor Swift Testing ships with Xcode Command Line Tools, so it cannot run until
# Xcode is installed. Locale rendering is environment-dependent and silently
# wrong rather than crashing, so it gets this executable check in the meantime.
#
# Usage: ./scripts/verify-locale.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

swiftc \
    -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
    "$REPO_ROOT/ios/Anees/Core/AppLocale.swift" \
    "$REPO_ROOT/scripts/locale-probe/main.swift" \
    -o "$BUILD_DIR/locale-probe"

"$BUILD_DIR/locale-probe"
