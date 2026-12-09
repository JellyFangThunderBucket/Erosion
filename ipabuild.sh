#!/usr/bin/env bash

set -euo pipefail

workspace="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
configuration=Release
artifact=CHROMATIK.ipa

case "${1:-}" in
    "") ;;
    --debug)
        configuration=Debug
        artifact=CHROMATIK.debug.ipa
        ;;
    *)
        echo "Usage: $0 [--debug]" >&2
        exit 2
        ;;
esac
if (( $# > 1 )); then
    echo "Usage: $0 [--debug]" >&2
    exit 2
fi

if ! command -v xcodebuild >/dev/null || ! xcrun --sdk iphoneos --show-sdk-path >/dev/null; then
    echo "The iOS SDK and a full Xcode installation are required." >&2
    exit 1
fi

mkdir -p "$workspace/build"
stage="$(mktemp -d "$workspace/build/chromatik.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

xcodebuild -project "$workspace/Erosion.xcodeproj" \
    -scheme Erosion \
    -configuration "$configuration" \
    -derivedDataPath "$stage/DerivedData" \
    -destination 'generic/platform=iOS' \
    build \
    CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO

mkdir "$stage/Payload"
app="$stage/Payload/Erosion.app"
ditto "$stage/DerivedData/Build/Products/$configuration-iphoneos/Erosion.app" "$app"

# Xcode may emit a linker ad-hoc signature even when provisioning is disabled.
if codesign --display "$app" >/dev/null 2>&1; then
    codesign --remove-signature "$app"
fi
rm -rf "$app/_CodeSignature"
rm -f "$app/embedded.mobileprovision"
cp "$workspace/LICENSE" "$app/LICENSE"

(
    cd "$stage"
    zip -qry "$artifact" Payload
    unzip -tq "$artifact"
)
mv -f "$stage/$artifact" "$workspace/$artifact"
printf 'Created %s\n' "$workspace/$artifact"
