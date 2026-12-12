#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="BatteryDiag"
DISPLAY_NAME="Battery Diag"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
VERSION="${VERSION:-0.2.0}"

echo "==> Building release binaries (SwiftPM)..."
cd "$ROOT_DIR"
EXTRA_ARGS=()
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then
    EXTRA_ARGS+=(--scratch-path "$SWIFT_SCRATCH_PATH")
fi
if [[ "${SWIFT_DISABLE_SANDBOX:-0}" == "1" ]]; then
    EXTRA_ARGS+=(--disable-sandbox)
fi

swift build -c release ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}

BIN_DIR="$(swift build -c release ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"} --show-bin-path)"
APP_BIN="$BIN_DIR/BatteryDiag"
CLI_BIN="$BIN_DIR/battery-diag"

echo "==> Packaging ${APP_NAME}.app..."
rm -rf "$DIST_DIR/MacBatteryDiag.app" "$DIST_DIR/mac-battery-diag" "$APP_BUNDLE" "$DIST_DIR/battery-diag"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$APP_BIN" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$CLI_BIN" "$DIST_DIR/battery-diag"

if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Assets/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
if [[ -f "$ROOT_DIR/Assets/AppLogo.png" ]]; then
    cp "$ROOT_DIR/Assets/AppLogo.png" "$APP_BUNDLE/Contents/Resources/AppLogo.png"
fi

# Strip debug symbols to minimize binary size
strip -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME" || true
strip -x "$DIST_DIR/battery-diag" || true

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.mactools.battery-diag</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing (no Apple Developer account required)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Creating release zip..."
(cd "$DIST_DIR" && rm -f MacBatteryDiag-*.zip "${APP_NAME}-${VERSION}.zip" && ditto -c -k --keepParent "${APP_NAME}.app" "${APP_NAME}-${VERSION}.zip")

echo ""
echo "✅ Packaging complete!"
du -sh "$APP_BUNDLE" "$DIST_DIR/battery-diag" "$DIST_DIR/${APP_NAME}-${VERSION}.zip"
