#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MacExplorer"
BUILD_DIR="$ROOT_DIR/.build/release"
APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"

echo "==> Building shared Rust core (explorer_core — aarch64 release)..."
export PATH="$HOME/.cargo/bin:$PATH"
cd "$ROOT_DIR/rust-core"
cargo build --release

echo "==> Building release binary (arm64 native)..."
cd "$ROOT_DIR"
swift build -c release

echo "==> Packaging ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources/Fonts"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [ -f "$ROOT_DIR/Resources/MacExplorer.icns" ]; then
    cp "$ROOT_DIR/Resources/MacExplorer.icns" "$APP_BUNDLE/Contents/Resources/MacExplorer.icns"
fi
if [ -d "$ROOT_DIR/Resources/Fonts" ]; then
    cp "$ROOT_DIR/Resources/Fonts/"*.ttf "$APP_BUNDLE/Contents/Resources/Fonts/" 2>/dev/null || true
fi

cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MacExplorer</string>
    <key>CFBundleIdentifier</key>
    <string>com.khogao.MacExplorer</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacExplorer</string>
    <key>CFBundleDisplayName</key>
    <string>MacExplorer</string>
    <key>CFBundleIconFile</key>
    <string>MacExplorer</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPhotoLibraryUsageDescription</key>
    <string>MacExplorer needs access to your Photos Library to browse, preview, and export your photos and videos.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

SIGN_IDENTITY="${MACEXPLORER_SIGN_IDENTITY:-Khogao Local Code Signing}"
if security find-identity -p codesigning | grep -q "$SIGN_IDENTITY"; then
    echo "==> Signing ${APP_BUNDLE} with persistent identity: ${SIGN_IDENTITY}..."
    codesign --force --deep --sign "$SIGN_IDENTITY" --identifier "com.khogao.MacExplorer" "$APP_BUNDLE"
else
    echo "==> Persistent identity '${SIGN_IDENTITY}' not found; falling back to ad-hoc signing..."
    codesign --force --deep --sign - --identifier "com.khogao.MacExplorer" "$APP_BUNDLE"
fi

echo "==> Done! Launch with:"
echo "    open \"$APP_BUNDLE\""
