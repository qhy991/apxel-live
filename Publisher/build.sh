#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/publisher"
app="$out/Apxel Publisher.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
compile_publisher() {
    swiftc -swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors Sources/ActionCard.swift Sources/Inference.swift Publisher/Chrome.swift Publisher/Draft.swift Publisher/TitleRevision.swift Publisher/PublisherBrain.swift "$@"
}
compile_publisher Publisher/Prepare.swift -o "$out/ApxelPrepare"
compile_publisher Publisher/CalendarPlan.swift Publisher/Composer.swift Publisher/GroupClick.swift Publisher/CreatorOptions.swift Publisher/ManagerRow.swift Publisher/ManagerIcon.swift Publisher/TitleEditor.swift Publisher/Publish.swift -o "$app/Contents/MacOS/ApxelPublisher"
cp "$out/ApxelPrepare" "$app/Contents/MacOS/"
cp Support/voice.py "$out/"
cp Publisher/prepare.py Publisher/inbox.py Support/voice.py "$app/Contents/Resources/"
cp "$HOME/Applications/Apxel Voice Local.app/Contents/Resources/Desk.icns" "$app/Contents/Resources/"
cp Publisher/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
