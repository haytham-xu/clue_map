#!/usr/bin/env bash
set -euo pipefail

task_repo_root="$(cd "$(dirname "$0")/.." && pwd)"
task_output="${1:-$task_repo_root/dist}"
task_buffer="${CLUE_MAP_BUILD_BUFFER:-$task_repo_root/.build/bundle-resources}"
mkdir -p "$task_output" "$task_buffer"
swift build --package-path "$task_repo_root" -c release
task_binary_dir="$(swift build --package-path "$task_repo_root" -c release --show-bin-path)"
task_app="$task_output/Clue Map.app"
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources"
cp "$task_binary_dir/ClueMap" "$task_app/Contents/MacOS/ClueMap"
cp "$task_repo_root/Resources/Info.plist" "$task_app/Contents/Info.plist"
if [[ -f "$task_repo_root/LICENSE" ]]; then
    cp "$task_repo_root/LICENSE" "$task_app/Contents/Resources/LICENSE"
fi
swift "$task_repo_root/scripts/GenerateIcon.swift" "$task_buffer/AppIcon.iconset"
iconutil -c icns "$task_buffer/AppIcon.iconset" -o "$task_app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$task_app"
printf '%s\n' "$task_app"
