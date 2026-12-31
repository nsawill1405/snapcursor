#!/bin/bash
# Builds the release binary and wraps it in dist/SnapCursor.app.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c release
swift build -c release --product SnapCursorMCP

APP="$ROOT/dist/SnapCursor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/release/SnapCursor" "$APP/Contents/MacOS/SnapCursor"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
xattr -cr "$APP" 2>/dev/null || true

# Ad-hoc signing is enough for local use. Accessibility permission survives
# rebuilds only while the binary stays the same; after rebuilding, toggle
# SnapCursor off and on in System Settings if it stops seeing targets.
codesign --force --sign - --identifier dev.william.snapcursor "$APP"

MCP="$ROOT/dist/SnapCursorMCP"
cp "$ROOT/.build/release/SnapCursorMCP" "$MCP"
chmod +x "$MCP"
codesign --force --sign - --identifier dev.william.snapcursor.mcp "$MCP"

echo "Built $APP"
codesign --verify --verbose=1 "$APP" 2>&1 | sed 's/^/  /'
echo "Built $MCP"
codesign --verify --verbose=1 "$MCP" 2>&1 | sed 's/^/  /'
