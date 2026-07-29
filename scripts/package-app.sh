#!/bin/sh
set -eu

root_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
app_dir="$root_dir/build/VolumeMixer.app"

mkdir -p "$app_dir/Contents/MacOS"
install -m 755 "$root_dir/.build/release/VolumeMixer" "$app_dir/Contents/MacOS/VolumeMixer"
install -m 644 "$root_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
codesign --force --sign - "$app_dir"

echo "$app_dir"
