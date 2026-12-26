#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD/build/computer/practice"
mkdir -p "$root"
ln -sfn "$PWD/build/release.noindex/Apxel Live.app/Contents/Resources/voice.py" "$root/voice.py"
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors -whole-module-optimization \
    -D PRACTICE Sources/{Actions,ComputerAction,ComputerAgent,ComputerSurface,Inference,Media,VisualGrounding}.swift \
    Tests/{ComputerLab,Practice}.swift -o "$root/Practice"
/usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' "$root/Practice" --check-practice
