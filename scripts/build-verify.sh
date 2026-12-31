#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE_ID="${DEVICE_ID:-${1:-}}"
# Uses SIM_NAME if given, otherwise the first iPhone simulator installed.
SIM_NAME="${SIM_NAME:-$(xcrun simctl list devices available | sed -nE 's/^ +(iPhone.*) \([0-9A-F-]{36}\).*/\1/p' | head -n 1)}"
[ -n "$SIM_NAME" ] || { echo "Nenhum simulador de iPhone instalado."; exit 1; }
BUNDLE_ID="com.alanicolas.controletv"
SCREENS_DIR="$PROJECT_DIR/.screens"

cd "$PROJECT_DIR"
mkdir -p "$SCREENS_DIR"

echo "=== 0. Checking project.yml against ControleTV.xcodeproj ==="
python3 "$PROJECT_DIR/scripts/check-project-sync.py"

echo "=== 0b. Checking WebSocket receive() timeouts ==="
python3 "$PROJECT_DIR/scripts/check-websocket-receive.py"

echo "=== 1. Generating Xcode project with xcodegen ==="
if command -v xcodegen >/dev/null; then
  xcodegen generate
else
  echo "xcodegen não instalado: usando o ControleTV.xcodeproj do repositório."
fi

echo "=== 2. Running unit tests on Simulator ($SIM_NAME) ==="
caffeinate -dims xcodebuild test \
  -project ControleTV.xcodeproj \
  -scheme ControleTV \
  -destination "platform=iOS Simulator,name=$SIM_NAME" \
  -derivedDataPath "$PROJECT_DIR/.derived"

echo "=== 3. Capturing Simulator screenshots ==="
SIM_UDID=$(xcrun simctl list devices available | grep -F "$SIM_NAME (" | head -n 1 | grep -Eo '[0-9A-F-]{36}')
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
