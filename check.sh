#!/bin/bash
# Runs the image engine's self-tests. Optional: pass photos to test them too.
source "$(dirname "$0")/scripts/core.sh"
swiftc "${flags[@]}" -I "$out" -L "$out" -lPhotoCore "$root/Sources/CoreCheck/main.swift" -o "$out/CoreCheck"
"$out/CoreCheck" "$@"
