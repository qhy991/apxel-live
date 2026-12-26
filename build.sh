#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MLX_ROOT="${MLX_ROOT:-$HOME/Agent4Kernel/apxinf-metal/devlocal/upstream-pr-merge/mlx-sdk}"
if [[ ! -d Brain/apxinf ]]; then
    ln -s "${APXINF_ROOT:-$HOME/Agent4Kernel/.worktrees/minicpm-inference-load}" Brain/apxinf
fi
app="$PWD/build/Apxel Voice.app"
base="$app/Contents"
mkdir -p "$base"/{MacOS,Resources,Frameworks}
cargo build --bin DeskBrain --manifest-path Brain/Cargo.toml --locked --offline --release -j 4
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -O -warnings-as-errors Sources/*.swift -o "$base/MacOS/ApxelDesk"
cp Brain/target/release/DeskBrain "$base/MacOS/"
cp Support/Info.plist "$base/"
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
