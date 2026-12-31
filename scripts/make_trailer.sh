#!/bin/bash
# Renders previews/trailer.mp4, previews/poster.png and the README GIFs.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

swiftc -O -o "$TMP/trailer_render" \
  Sources/SnapCore/Models.swift \
  Sources/SnapCore/CursorBrain.swift \
  Sources/SnapCore/OverlayScene.swift \
  scripts/trailer/main.swift \
  -framework AppKit -framework CoreGraphics -framework ImageIO

python3 scripts/trailer/audio.py "$TMP/soundtrack.wav"

mkdir -p previews
"$TMP/trailer_render" 2>"$TMP/render.log" | ffmpeg -y -hide_banner -loglevel error \
  -f rawvideo -pix_fmt bgra -s 1920x1080 -r 30 -i - \
  -i "$TMP/soundtrack.wav" \
  -c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -profile:v high -level 4.1 -r 30 \
  -movflags +faststart -c:a aac -b:a 192k -ar 48000 -af volume=-0.5dB -shortest \
  previews/trailer.mp4
cat "$TMP/render.log"

"$TMP/trailer_render" --still 6.25 previews/poster.png >/dev/null 2>&1

render_gif() {
  local start="$1" duration="$2" width="$3" output="$4"
  ffmpeg -y -hide_banner -loglevel error -ss "$start" -t "$duration" -i previews/trailer.mp4 \
    -vf "fps=15,scale=${width}:-1:flags=lanczos,palettegen=stats_mode=diff" "$TMP/palette.png"
  ffmpeg -y -hide_banner -loglevel error -ss "$start" -t "$duration" -i previews/trailer.mp4 -i "$TMP/palette.png" \
    -lavfi "fps=15,scale=${width}:-1:flags=lanczos[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" \
    -loop 0 "$output"
}

render_gif 5.2 7.7 960 previews/hero.gif
render_gif 13.0 6.2 900 previews/targets.gif

echo "Trailer files written to previews/"
