# Shared by build.sh and check.sh: compiles the PhotoCore library.
# Uses swiftc directly so only Apple's Command Line Tools are needed, not Xcode.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="$root/.build"
flags=(-O -wmo -swift-version 5 -target "$(uname -m)-apple-macosx14.0")
mkdir -p "$out"
# Rebuild only when a source file (or this script) is newer than the library.
if [ ! -f "$out/libPhotoCore.a" ] || [ -n "$(find "$root/Sources/PhotoCore" "$root/scripts/core.sh" -newer "$out/libPhotoCore.a" -print -quit)" ]; then
  echo "Building image engine…"
  swiftc "${flags[@]}" -enable-testing -parse-as-library -emit-library -static -emit-module \
    -module-name PhotoCore -emit-module-path "$out/PhotoCore.swiftmodule" \
    "$root"/Sources/PhotoCore/*.swift -o "$out/libPhotoCore.a"
fi
