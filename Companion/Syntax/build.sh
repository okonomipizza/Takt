#!/bin/bash
set -euo pipefail
out=.build/reader-syntax
mkdir -p "$out"
langs=(zig go javascript typescript python rust nix swift c cpp)
args=(-A tree-sitter.src)
for lang in "${langs[@]}"; do args+=(-A "tree-sitter-grammars.tree-sitter-$lang.src"); done
sources=($(nix-build '<nixpkgs>' --no-out-link "${args[@]}"))
test "${#sources[@]}" -eq 11
runtime=${sources[0]}/lib
compile() {
  local input=$1 obj=$2
  if [[ ! -f "$out/$obj.o" || "$(cat "$out/$obj.key")" != "$input" ]]; then
    clang -O2 -I"$runtime/include" -I"$(dirname "$input")" -c "$input" -o "$out/$obj.o"
    echo "$input" > "$out/$obj.key"
  fi
}
compile "$runtime/src/lib.c" runtime
cp "${sources[0]}/LICENSE" "$out/LICENSE.tmp"
chmod u+w "$out/LICENSE.tmp"
objects=("$out/runtime.o")
for i in "${!langs[@]}"; do
  lang=${langs[i]}
  src=${sources[i+1]}
  printf '\n\ntree-sitter-%s\n' "$lang" >> "$out/LICENSE.tmp"
  cat "$src/LICENSE" >> "$out/LICENSE.tmp"
  cp -f "$src/queries/highlights.scm" "$out/$lang.scm"
  for variant in "$lang" $([[ "$lang" == typescript ]] && echo tsx); do
    dir="$src/src"
    if [[ "$lang" == typescript ]]; then dir="$src/$variant/src"; fi
    for unit in parser scanner; do
      if [[ -f "$dir/$unit.c" ]]; then
        compile "$dir/$unit.c" "$variant-$unit"
        objects+=("$out/$variant-$unit.o")
      fi
    done
  done
done
mv "$out/LICENSE.tmp" "$out/LICENSE"
ar rcs "$out/syntax.a" "${objects[@]}"
clang -O2 -I"$runtime/include" -c Companion/Syntax/Ink.c -o "$out/Ink.o"
ar rcs "$out/syntax.a" "$out/Ink.o"
