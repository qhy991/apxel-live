#!/bin/bash
set -euo pipefail
dir="${1:?Supply a directory for the test WAV files}"
mkdir -p "$dir"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sample() {
    say -v Tingting -r 170 -o "$tmp/$1.aiff" "$2"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$tmp/$1.aiff" "$dir/$1.wav"
}
sample calc '请帮我打开计算器。'
sample calendar '帮我打开日历。'
sample chrome '请打开谷歌浏览器。'
sample google '请帮我打开 Google。'
sample bar '请点击显示边栏。'
sample close '请点击隐藏边栏。'
sample stop '取消操作，不要点击任何按钮。'
sample product '打开计算器，帮我算一下，一百二十八乘以三十六，再把结果告诉我。'
