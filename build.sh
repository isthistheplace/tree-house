#!/bin/bash
# Builds "Tree House.app" in this folder. Add --run to open it afterwards.
source "$(dirname "$0")/scripts/core.sh"
echo "Building app…"
swiftc "${flags[@]}" -parse-as-library -module-name TreeHouse -I "$out" -L "$out" -lPhotoCore \
  "$root"/Sources/Shared/*.swift "$root"/Sources/TreeHouse/*.swift -o "$out/TreeHouse"
mark="$root/Sources/Shared/TreeMark.swift"
if [ ! -f "$out/AppIcon.icns" ] || [ "$mark" -nt "$out/AppIcon.icns" ] || [ "$root/scripts/make-icon.swift" -nt "$out/AppIcon.icns" ]; then
  swiftc "${flags[@]}" -parse-as-library "$root/scripts/make-icon.swift" "$mark" -o "$out/make-icon"
  "$out/make-icon" "$out/AppIcon.iconset"
  iconutil -c icns "$out/AppIcon.iconset" -o "$out/AppIcon.icns"
fi
app="$root/Tree House.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$root/Info.plist" "$app/Contents/Info.plist"
cp "$out/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$out/TreeHouse" "$app/Contents/MacOS/TreeHouse"
codesign --force --sign - "$app" 2>/dev/null
touch "$app"
echo "Built $app"
if [ "${1:-}" = "--run" ]; then open "$app"; fi
