#!/bin/bash
# Builds ClipStack.app into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

if [ ! -f Resources/AppIcon.icns ]; then
  swift scripts/make-icon.swift Resources/AppIcon.icns
fi

APP="build/ClipStack.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/ClipStack "$APP/Contents/MacOS/ClipStack"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A stable signing identity keeps the Accessibility permission across rebuilds.
# scripts/make-signing-cert.sh creates one. Without it we sign ad hoc, and macOS
# treats every rebuild as a new app (Accessibility has to be granted again).
IDENTITY="${CLIPSTACK_SIGN_IDENTITY:-ClipStack Local Signing}"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force -s "$IDENTITY" "$APP"
else
  echo "warning: no \"$IDENTITY\" certificate; signing ad hoc (run scripts/make-signing-cert.sh)"
  codesign --force -s - "$APP"
fi
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
  DEST="/Applications/ClipStack.app"
  pkill -x ClipStack 2>/dev/null && sleep 0.5 || true
  rm -rf "$DEST" "$HOME/Applications/ClipStack.app"   # (older builds were installed in ~/Applications)
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and launched $DEST"
fi
