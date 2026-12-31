#!/bin/bash
# Records the real cursor, AX scan and overlay in the demo panel.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build --product SnapCursor

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
LOG="$TMP/demo.log"
MOV="$TMP/demo.mov"

.build/debug/SnapCursor --demo >"$LOG" 2>&1 &
DEMO_PID=$!

READY=0
for _ in $(seq 1 240); do
  if grep -q "DEMO READY" "$LOG" 2>/dev/null; then
    READY=1
    break
  fi
  if ! kill -0 "$DEMO_PID" 2>/dev/null; then
    break
  fi
  sleep 0.05
done

if [ "$READY" -ne 1 ]; then
  echo "Demo did not become ready:" >&2
  cat "$LOG" >&2 || true
  kill "$DEMO_PID" 2>/dev/null || true
  exit 1
fi

RECT="$(awk '/DEMO RECT/{print $3}' "$LOG" | tail -1)"
if [ -z "$RECT" ]; then
  echo "Demo did not report its panel rectangle:" >&2
  cat "$LOG" >&2 || true
  kill "$DEMO_PID" 2>/dev/null || true
  exit 1
fi

# Record only the demo panel, including the real cursor and overlay panels.
screencapture -x -v -V9.2 -R "$RECT" -C "$MOV"
wait "$DEMO_PID" || true
cat "$LOG"

mkdir -p previews
ffmpeg -y -hide_banner -loglevel error -i "$MOV" -t 7.4 \
  -vf "fps=30,scale=1280:800:flags=lanczos" -an \
  -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -movflags +faststart \
  previews/demo.mp4

ffmpeg -y -hide_banner -loglevel error -i previews/demo.mp4 \
  -vf "fps=15,scale=960:-1:flags=lanczos,palettegen=stats_mode=diff" "$TMP/palette.png"
ffmpeg -y -hide_banner -loglevel error -i previews/demo.mp4 -i "$TMP/palette.png" \
  -lavfi "fps=15,scale=960:-1:flags=lanczos[x];[x][1:v]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" \
  -loop 0 previews/hero.gif

echo "Wrote previews/demo.mp4 and previews/hero.gif"
