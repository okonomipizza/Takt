#!/bin/bash
set -euo pipefail
app="$1"
out="$2"
mkdir -p "$app/Frameworks" "$app/Resources" "$out"
lib=$(nix-build '<nixpkgs>' -A libghostty-vt --no-out-link)
dev=$(nix-build '<nixpkgs>' -A libghostty-vt.dev --no-out-link)
target="$app/Frameworks/libghostty-vt.dylib"
cp -L "$lib/lib/libghostty-vt.dylib" "$target"
chmod u+w "$target"
install_name_tool -id '@executable_path/../Frameworks/libghostty-vt.dylib' "$target"
codesign --force --sign - "$target"
install -m 644 Terminal/Ghostty-LICENSE "$app/Resources/Ghostty-LICENSE"
clang -target arm64-apple-macosx26.0 -O2 -I"$dev/include" -c Terminal/TaktVT.c -o "$out/TaktVT.o"
