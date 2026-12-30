#!/bin/bash
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ "$1" == */duplex-ref.wav ]]; then
    say -v Tingting -r 190 -o "$tmp/guide.aiff" '你好。'
else
    say -v Tingting -r 195 -o "$tmp/guide.aiff" '请从图中选出对应的操作编号。只能回答一个数字，取消或没有匹配就回答零。'
fi
afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/guide.aiff" "$tmp/guide.wav"
install -m 644 "$tmp/guide.wav" "$1"
