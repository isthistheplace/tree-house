#!/bin/bash
# Builds Safelight.app in this folder. Add --run to open it afterwards.
source "$(dirname "$0")/scripts/core.sh"
echo "Building app…"
swiftc "${flags[@]}" -parse-as-library -module-name Safelight -I "$out" -L "$out" -lPhotoCore \
  "$root"/Sources/Safelight/*.swift -o "$out/Safelight"
app="$root/Safelight.app"
mkdir -p "$app/Contents/MacOS"
cp "$root/Info.plist" "$app/Contents/Info.plist"
cp "$out/Safelight" "$app/Contents/MacOS/Safelight"
codesign --force --sign - "$app" 2>/dev/null
echo "Built $app"
if [ "${1:-}" = "--run" ]; then open "$app"; fi
