#!/bin/bash
# Renders README screenshots (docs/*.png) from sample data. Never touches your real history:
# a separate ClipStack instance runs with its own data folder in screenshot mode and quits.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_BIN="${APP_BIN:-build/ClipStack.app/Contents/MacOS/ClipStack}"
[ -x "$APP_BIN" ] || ./build.sh
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p docs "$WORK/data" "$WORK/shots"

WALLPAPER="/System/Library/Desktop Pictures/iMac Blue.heic"
sips -s format png -Z 360 "$WALLPAPER" --out "$WORK/thumb.png" >/dev/null
sips -s format png -Z 1280 "$WALLPAPER" --out "$WORK/image.png" >/dev/null

# First run creates the database schema, then we fill it with sample items.
CLIPSTACK_DATA_DIR="$WORK/data" CLIPSTACK_SNAPSHOT_DIR="$WORK/shots" "$APP_BIN"
python3 -I scripts/seed-demo.py "$WORK/data/history.sqlite" "$WORK/thumb.png" "$WORK/image.png"

for appearance in dark light; do
  CLIPSTACK_DATA_DIR="$WORK/data" CLIPSTACK_SNAPSHOT_DIR="$WORK/shots" CLIPSTACK_APPEARANCE=$appearance "$APP_BIN"
done
for shot in "$WORK"/shots/*.png; do
  swift scripts/frame-screenshot.swift "$shot" "docs/$(basename "$shot")"
done

# App icon for the README header.
sips -s format png -Z 256 Resources/AppIcon.icns --out docs/icon.png >/dev/null
ls -1 docs
