#!/usr/bin/env bash
# Build HarmonyMirror and assemble a runnable .app bundle.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/env.sh"

CONFIG="${1:-debug}"
cd "$HM_MAC_DIR"

if [[ "$CONFIG" == "release" ]]; then
  swift build -c release
  BIN_DIR="$HM_MAC_DIR/.build/release"
else
  swift build
  BIN_DIR="$HM_MAC_DIR/.build/debug"
fi

APP="$HM_PROJECT_ROOT/build/HarmonyMirror.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/HarmonyMirror" "$APP/Contents/MacOS/HarmonyMirror"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Harmony Mirror</string>
  <key>CFBundleDisplayName</key><string>Harmony Mirror</string>
  <key>CFBundleIdentifier</key><string>com.harmonymirror.app</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleExecutable</key><string>HarmonyMirror</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSLocalNetworkUsageDescription</key>
  <string>Connects to the device mirror stream over a local hdc-forwarded port.</string>
</dict>
</plist>
PLIST

cat > "$APP/Contents/MacOS/launch-env" <<EOF
# Optional: pin the hdc path for the bundled app.
export HDC="$HDC"
EOF

# Ad-hoc codesign so the app runs without quarantine prompts locally.
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "Built: $APP"
