#!/bin/sh
set -eu

root_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
: "${VERSION:?Set VERSION, for example 0.1.0}"
: "${CODESIGN_IDENTITY:?Set CODESIGN_IDENTITY to your Developer ID Application certificate}"
: "${NOTARY_PROFILE:?Set NOTARY_PROFILE to an xcrun notarytool keychain profile}"
BUILD_NUMBER=${BUILD_NUMBER:-1}

if [ "$CODESIGN_IDENTITY" = "-" ]; then
    echo "A Developer ID Application identity is required for release" >&2
    exit 1
fi

swift build -c release
VERSION="$VERSION" \
BUILD_NUMBER="$BUILD_NUMBER" \
CODESIGN_IDENTITY="$CODESIGN_IDENTITY" \
    "$root_dir/scripts/package-app.sh"

app_dir="$root_dir/build/VolumeMixer.app"
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/volume-mixer-release.XXXXXX")
trap 'rm -rf "$temp_dir"' EXIT
ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$temp_dir/VolumeMixer.zip"
xcrun notarytool submit "$temp_dir/VolumeMixer.zip" \
    --keychain-profile "$NOTARY_PROFILE" \
    --wait
xcrun stapler staple "$app_dir"
xcrun stapler validate "$app_dir"
codesign --verify --deep --strict "$app_dir"
spctl --assess --type execute --verbose=2 "$app_dir"

archive="$root_dir/build/VolumeMixer-$VERSION.zip"
rm -f "$archive"
ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$archive"
echo "$archive"
