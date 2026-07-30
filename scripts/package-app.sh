#!/bin/sh
set -eu

root_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
app_dir="$root_dir/build/VolumeMixer.app"

mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
install -m 755 "$root_dir/.build/release/VolumeMixer" "$app_dir/Contents/MacOS/VolumeMixer"
install -m 644 "$root_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
install -m 644 "$root_dir/Resources/AppIcon.icns" "$app_dir/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app_dir"

echo "$app_dir"
