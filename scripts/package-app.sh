#!/bin/sh
set -eu

root_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
app_dir="$root_dir/build/VolumeMixer.app"
version=${VERSION:-0.1.0}
build_number=${BUILD_NUMBER:-1}
identity=${CODESIGN_IDENTITY:--}

case "$version" in
    ""|*[!0-9.]*)
        echo "VERSION must contain only digits and dots" >&2
        exit 1
        ;;
esac
case "$build_number" in
    ""|*[!0-9]*)
        echo "BUILD_NUMBER must be a positive integer" >&2
        exit 1
        ;;
esac

mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
install -m 755 "$root_dir/.build/release/VolumeMixer" "$app_dir/Contents/MacOS/VolumeMixer"
install -m 644 "$root_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
install -m 644 "$root_dir/Resources/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$app_dir/Contents/Info.plist"

if [ "$identity" = "-" ]; then
    codesign --force --sign - "$app_dir"
else
    codesign --force --options runtime --timestamp --sign "$identity" "$app_dir"
fi

echo "$app_dir"
