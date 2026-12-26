#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
if [ "$#" != 2 ]; then
    echo 'Usage: Publisher/publish.sh /absolute/path/cards.zip "creator display name"' >&2
    exit 2
fi
app="$HOME/Applications/Apxel Live.app"
codesign --verify --strict --deep "$app"
prepared=$(Publisher/stage.sh "$1" "$2")
printf '%s\n' "$prepared"
job=$(printf '%s\n' "$prepared" | sed -n 's/^APXEL_JOB=//p')
test -s "$job/draft.sha256"
"$app/Contents/MacOS/ApxelDesk" --prepare-publish "$job" "$2" --classify
/usr/bin/open -n -g -W --stdout "$job/session.log" --stderr "$job/session.err" "$app" --args --schedule "$job" "$2"
cat "$job/session.log"
grep -Eq '^STATE (scheduled|listed) ' "$job/session.log"
