#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="${1:-$HOME/Code/Apps/ControleTV}"
SIM_NAME="iPhone 18 Pro"
DEVICE_ID="${DEVICE_ID:-${1:-}}"
BUNDLE_ID="com.alanicolas.controletv"
SCREENS_DIR="$PROJECT_DIR/.screens"

cd "$PROJECT_DIR"
mkdir -p "$SCREENS_DIR"

echo "=== 1. Generating Xcode project with xcodegen ==="
xcodegen generate

echo "=== 2. Running unit tests on Simulator ($SIM_NAME) ==="
caffeinate -dims xcodebuild test \
  -project ControleTV.xcodeproj \
  -scheme ControleTV \
  -destination "platform=iOS Simulator,name=$SIM_NAME" \
  -derivedDataPath "$PROJECT_DIR/.derived"

echo "=== 3. Capturing Simulator screenshots ==="
SIM_UDID=$(xcrun simctl list devices available | grep "$SIM_NAME" | head -n 1 | grep -Eo '[0-9A-F-]{36}')
xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
APP_SIM_PATH="$PROJECT_DIR/.derived/Build/Products/Debug-iphonesimulator/ControleTV.app"
xcrun simctl install "$SIM_UDID" "$APP_SIM_PATH"

for mode in "01_remote:--demo-ui" "02_touchpad:--demo-touchpad" "03_discovery:--demo-discovery"; do
  name="${mode%%:*}"
  arg="${mode##*:}"
  xcrun simctl terminate "$SIM_UDID" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl launch "$SIM_UDID" "$BUNDLE_ID" "$arg"
  sleep 2
  xcrun simctl io "$SIM_UDID" screenshot "$SCREENS_DIR/${name}.png"
done

echo "=== 4. Building signed Release for iOS device ==="
caffeinate -dims xcodebuild build \
  -project ControleTV.xcodeproj \
  -scheme ControleTV \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$PROJECT_DIR/.derived-device" \
  DEVELOPMENT_TEAM=CD27X5XRM5 \
  -allowProvisioningUpdates

RELEASE_APP="$PROJECT_DIR/.derived-device/Build/Products/Release-iphoneos/ControleTV.app"
echo "Signed Release app: $RELEASE_APP"

echo "=== 5. Checking device ($DEVICE_ID) ==="
if [ -n "$DEVICE_ID" ] && xcrun devicectl list devices | grep -q "$DEVICE_ID"; then
  xcrun devicectl device install app --device "$DEVICE_ID" "$RELEASE_APP" && echo "INSTALLED_ON_IPHONE=1" || echo "INSTALLED_ON_IPHONE=0"
else
  echo "INSTALLED_ON_IPHONE=0 (device not listed)"
fi
