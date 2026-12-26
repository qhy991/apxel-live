#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
test "$#" = 2 && test -n "$1" && test -n "$2" || { echo "Apxel needs an archive and an exact creator name." >&2; exit 1; }
sourceFile=$1
account=$2
app="$HOME/Applications/Apxel Live.app"
jobs="$HOME/Library/Application Support/Apxel Publisher/Jobs"
mkdir -p "$jobs"
job="$(mktemp -d "$jobs/job.XXXXXXXX")"
echo "APXEL_JOB=$job"
/usr/bin/python3 -I "$app/Contents/Resources/prepare.py" "$sourceFile" "$job"
"$app/Contents/MacOS/ApxelDesk" --prepare-publish "$job" "$account"
