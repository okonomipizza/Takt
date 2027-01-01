#!/bin/bash
set -euo pipefail
cache="$1/whisper-1.8.2"
out="$2"
mkdir -p "$cache" "$out"
fetch() {
    local file="$cache/$1" url="$2" hash="$3"
    if ! test -f "$file"; then
        curl -fsSL --retry 3 "$url" -o "$file.part"
        echo "$hash  $file.part" | shasum -a 256 -c -
        mv "$file.part" "$file"
    fi
    echo "$hash  $file" | shasum -a 256 -c -
}
fetch w.tar.gz https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.8.2 bcee25589bb8052d9e155369f6759a05729a2022d2a8085c1aa4345108523077
src="$cache/whisper.cpp-1.8.2"
build="$cache/build"
if ! test -f "$src/include/whisper.h"; then tar xzf "$cache/w.tar.gz" -C "$cache"; fi
cm="$(nix-build '<nixpkgs>' -A cmake --no-out-link)/bin/cmake"
"$cm" -S "$src" -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF -DGGML_NATIVE=OFF \
    -DGGML_BLAS=OFF -DGGML_CCACHE=OFF
"$cm" --build "$build" -j 6
clang++ -std=c++17 -target arm64-apple-macosx26.0 -O2 -I"$src/include" -I"$src/ggml/include" -c Whisper/TaktWhisper.cpp -o "$out/whisper.o"
libtool -static -o "$out/libTaktWhisper.a" "$out/whisper.o" "$build/src/libwhisper.a" "$build"/ggml/src/libggml*.a "$build/ggml/src/ggml-metal/libggml-metal.a"
if [[ -n "${3:-}" ]]; then
    fetch small-q5.bin https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb
    install -m 644 "$cache/small-q5.bin" "$3/ggml-small.bin"
    install -m 644 "$src/LICENSE" "$3/whisper.cpp-LICENSE"
    install -m 644 Whisper/Model-LICENSE "$3/Whisper-Model-LICENSE"
fi
if [[ -n "${4:-}" ]]; then
    lib="$4/libTaktWhisper.dylib"
    clang++ -dynamiclib -target arm64-apple-macosx26.0 -install_name '@executable_path/../Frameworks/libTaktWhisper.dylib' \
        -Xlinker -force_load -Xlinker "$out/libTaktWhisper.a" -framework Accelerate -framework MetalKit -framework Metal -framework Foundation \
        -Xlinker -exported_symbol -Xlinker '_takt_*' -o "$lib"
    codesign --force --sign - "$lib"
fi
