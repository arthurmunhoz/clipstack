#!/bin/bash
# Builds ClipStack for Mac into ./build. Pass --install to copy it to /Applications and launch it.
# Pass --ios to build and install the iPhone app on a connected device instead (CLIPSTACK_DEVICE=<udid>).
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

DERIVED="build/DerivedData"

if [ "${1:-}" = "--ios" ]; then
  xcodebuild -project ClipStack.xcodeproj -scheme ClipStack-iOS -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration -quiet build
  APP="$DERIVED/Build/Products/Release-iphoneos/ClipStack.app"
  DEVICE="${CLIPSTACK_DEVICE:-$(xcrun devicectl list devices 2>/dev/null | grep 'physical' | grep -E 'available|connected' | grep -oE '[0-9A-F]{8}-[0-9A-F]{16}|[0-9A-F-]{36}' | head -1)}"
  xcrun devicectl device install app --device "$DEVICE" "$APP"
  xcrun devicectl device process launch --device "$DEVICE" com.bluedevils.clipstack || true
  exit 0
fi

xcodebuild -project ClipStack.xcodeproj -scheme ClipStack-Mac -configuration Release \
  -derivedDataPath "$DERIVED" -allowProvisioningUpdates -quiet build
rm -rf build/ClipStack.app
cp -R "$DERIVED/Build/Products/Release/ClipStack.app" build/ClipStack.app
echo "Built build/ClipStack.app"

if [ "${1:-}" = "--install" ]; then
  DEST="/Applications/ClipStack.app"
  pkill -x ClipStack 2>/dev/null && sleep 0.5 || true
  rm -rf "$DEST"
  cp -R build/ClipStack.app "$DEST"
  open "$DEST"
  echo "Installed and launched $DEST"
fi
