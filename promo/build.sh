#!/usr/bin/env bash
# Builds promo/pluck-intro.mp4. Needs Google Chrome, Node 22+, ffmpeg, and Python 3 with numpy + scipy.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p build
python3 audio.py build/audio.wav
[[ "${1:-}" == "--audio-only" ]] || node render.mjs
# Two-pass loudness: measure, then apply. -14 LUFS suits web and social players.
m=$(ffmpeg -hide_banner -nostats -i build/audio.wav -af loudnorm=I=-14:TP=-1.2:LRA=11:print_format=json -f null - 2>&1 | sed -n '/^{/,/^}/p')
v() { python3 -c 'import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$m" "$1"; }
gain=$(python3 -c "print(-14 - ($(v input_i)))")
ffmpeg -y -loglevel error -i build/audio.wav -af "volume=${gain}dB,aresample=192000,alimiter=limit=0.84:attack=2:release=60:level=disabled,aresample=48000" build/master.wav
ffmpeg -y -loglevel error -i build/video.mp4 -i build/master.wav -c:v copy -c:a aac -b:a 256k -shortest -movflags +faststart pluck-intro.mp4
