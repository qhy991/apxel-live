#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MLX_ROOT="${MLX_ROOT:-$HOME/Agent4Kernel/apxinf-metal/devlocal/upstream-pr-merge/mlx-sdk}"
if [[ ! -d Brain/apxinf ]]; then
    ln -s "${APXINF_ROOT:-$HOME/Agent4Kernel/.worktrees/minicpm-inference-load}" Brain/apxinf
fi
app="$PWD/build/release.noindex/Apxel Live.app"
base="$app/Contents"
mkdir -p "$base"/{MacOS,Resources,Frameworks}
cargo build --bin DeskBrain --manifest-path Brain/Cargo.toml --locked --offline --release -j 4
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O -warnings-as-errors Sources/*.swift Publisher/*.swift -o "$base/MacOS/ApxelDesk"
cp Brain/target/release/DeskBrain "$base/MacOS/"
cp Support/Info.plist "$base/"
/usr/bin/python3 Support/build_voice.py "$base"
if [[ -n "${APXEL_OMNI55_ROOT:-}" ]]; then
    root="$APXEL_OMNI55_ROOT"
    if [[ "$(git -C "$root/src" rev-parse HEAD)" != 0f7114f0cbe46ae487f6befe2ccd38afaff20ff2 ]]; then
        echo "Expected OpenBMB/llama.cpp-omni 0f7114f in $root/src" >&2
        exit 1
    fi
    cmake -S Support/Omni55 -B "$root/apxel" -DCMAKE_BUILD_TYPE=Release -DOMNI_ROOT="$root/src"
    cmake --build "$root/apxel" --target desk-omni55 -j 3
    install -m 755 "$root/apxel/desk-omni55" "$base/MacOS/desk-omni55"
    bash Support/make_guide.sh "$base/Resources/duplex-ref.wav"
    cp "$root/src/LICENSE" "$base/Resources/LICENSE-omni55"
    codesign -f -s - "$base/MacOS/desk-omni55"
else
    rm -f "$base/Resources/duplex-ref.wav" "$base/MacOS/desk-omni55" "$base/Resources/LICENSE-omni55"
fi
cp Support/voice.py Publisher/inbox.py Publisher/prepare.py "$base/Resources/"
cp "$HOME/Research/minicpm-o/build/bin/default.metallib" "$base/Resources/"
ln -sfn ../Resources/default.metallib "$base/MacOS/default.metallib"
bash Support/make_guide.sh "$base/Resources/guide.wav"
omni="$HOME/Research/minicpm-v-ios-deploy/app/llama.cpp-omni"
cp "$omni/tools/omni/assets/default_ref_audio/default_ref_audio.wav" "$base/Resources/reference.wav"
cp "$omni/LICENSE" "$base/Resources/LICENSE-omni"
swift Support/Icon.swift
iconutil -c icns build/Desk.iconset -o "$base/Resources/Desk.icns"
cp "$MLX_ROOT/lib/libmlx.dylib" "$base/Frameworks/"
if otool -L "$base/Frameworks/libmlx.dylib" | grep -F '@rpath/libjaccl.dylib' >/dev/null; then
    cp "$MLX_ROOT/lib/libjaccl.dylib" "$base/Frameworks/"
    codesign -f -s - "$base/Frameworks/libjaccl.dylib"
fi
cp "$MLX_ROOT/lib/mlx.metallib" "$base/Resources/"
ln -sfn ../Resources/mlx.metallib "$base/Frameworks/mlx.metallib"
cp Brain/apxinf/{LICENSE,NOTICE} "$base/Resources/"
for file in "$base/Frameworks/libmlx.dylib" "$base/MacOS/DeskBrain" "$app"; do
    codesign -f -s - "$file"
done
codesign --verify --deep --strict "$app"
