#!/usr/bin/env bash
set -euo pipefail

task_repo_root="$(cd "$(dirname "$0")/.." && pwd)"
if (($# > 0)); then
    printf 'Usage: %s\n' "$0" >&2
    exit 2
fi
task_output="$task_repo_root/dist"
task_buffer="${CLUE_MAP_BUILD_BUFFER:-$task_repo_root/.build/bundle-resources}"
mkdir -p "$task_output" "$task_buffer"
swift build --package-path "$task_repo_root" -c release
task_binary_dir="$(swift build --package-path "$task_repo_root" -c release --show-bin-path)"
task_app="$task_output/Clue Map.app"
rm -rf -- "$task_app"
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources"
cp "$task_binary_dir/ClueMap" "$task_app/Contents/MacOS/ClueMap"
cp "$task_repo_root/Resources/Info.plist" "$task_app/Contents/Info.plist"
for task_resource in "$task_binary_dir"/*.bundle; do
    if [[ -d "$task_resource" ]]; then
        cp -R "$task_resource" "$task_app/Contents/Resources/"
    fi
done
if [[ -f "$task_repo_root/LICENSE" ]]; then
    cp "$task_repo_root/LICENSE" "$task_app/Contents/Resources/LICENSE"
fi
swift "$task_repo_root/scripts/GenerateIcon.swift" "$task_buffer/AppIcon.iconset"
iconutil -c icns "$task_buffer/AppIcon.iconset" -o "$task_app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$task_app"
printf '%s\n' "$task_app"
