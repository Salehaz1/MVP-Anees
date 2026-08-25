#!/usr/bin/env bash
#
# Builds the iOS app.
#
#   ./scripts/build-ios.sh check      compile only, no signing — needs no account
#   ./scripts/build-ios.sh simulator  build and install on a booted simulator
#   ./scripts/build-ios.sh archive    signed archive for TestFlight
#
# `check` is the one that works without an Apple Developer account. It answers
# the only question that matters day to day — does this compile for iOS — and
# is what CI should run.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT/ios"

MODE="${1:-check}"
DERIVED="${DERIVED_DATA:-/tmp/anees-derived}"
ARCHIVE="$DERIVED/Anees.xcarchive"

if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "xcodebuild not found — install Xcode."
    exit 1
fi

# The project is generated from project.yml, so regenerate before building.
# Otherwise a file added since the last generate is simply not compiled, and the
# build passes without it.
if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate >/dev/null
fi

# Only the lines worth reading. xcodebuild's full output is thousands of lines
# and burying three errors in it is how they get missed.
filter() {
    grep -E "error:|warning: .*(deprecated|unused|never)|BUILD (SUCCEEDED|FAILED)|ARCHIVE (SUCCEEDED|FAILED)" \
        | grep -v "unused-but-set" \
        || true
}

case "$MODE" in
check)
    echo "Compiling for iOS (unsigned)..."
    xcodebuild -project Anees.xcodeproj -scheme Anees \
        -sdk iphoneos -configuration Release \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$DERIVED" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
        build 2>&1 | filter
    ;;

simulator)
    device="$(xcrun simctl list devices booted -j 2>/dev/null | grep -o '"udid" : "[^"]*"' | head -1 | cut -d'"' -f4)"
    if [ -z "$device" ]; then
        echo "No booted simulator. Start one first:"
        echo "  xcrun simctl boot 'iPhone 16' && open -a Simulator"
        exit 1
    fi
    # Same reason as the Xcode scheme's pre-action in ios/project.yml: launching
    # against a stopped backend produces a connection error that reads as a
    # network fault. No-op when it is already serving, and never fatal.
    "$REPO_ROOT/scripts/dev.sh" --ensure --ml || true

    echo "Building for simulator $device..."
    xcodebuild -project Anees.xcodeproj -scheme Anees \
        -sdk iphonesimulator -configuration Debug \
        -destination "id=$device" -derivedDataPath "$DERIVED" \
        build 2>&1 | filter
    app="$(find "$DERIVED/Build/Products" -name 'Anees.app' -maxdepth 3 | head -1)"
    [ -n "$app" ] && xcrun simctl install "$device" "$app" \
        && xcrun simctl launch "$device" com.anees.app
    ;;

archive)
    # Needs an Apple Developer Program account. Everything up to this point
    # does not.
    echo "Archiving..."
    xcodebuild -project Anees.xcodeproj -scheme Anees \
        -configuration Release -destination 'generic/platform=iOS' \
        -archivePath "$ARCHIVE" -derivedDataPath "$DERIVED" \
        archive 2>&1 | filter

    [ -d "$ARCHIVE" ] || { echo "No archive produced."; exit 1; }

    echo "Exporting..."
    xcodebuild -exportArchive -archivePath "$ARCHIVE" \
        -exportOptionsPlist ExportOptions.plist \
        -exportPath "$DERIVED/export" 2>&1 | filter

    echo
    echo "Archive: $ARCHIVE"
    echo "Upload with:"
    echo "  xcrun altool --upload-app -f $DERIVED/export/Anees.ipa \\"
    echo "               -t ios --apiKey KEY_ID --apiIssuer ISSUER_ID"
    ;;

*)
    echo "Usage: $0 [check|simulator|archive]"
    exit 1
    ;;
esac
