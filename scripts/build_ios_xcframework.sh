#!/usr/bin/env bash
set -euo pipefail

# Builds explorer_core (Rust) for iOS device (arm64) + iOS Simulator (arm64)
# and packages ExplorerCore.xcframework for PadExplorer.
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
RUST_DIR="$ROOT_DIR/rust-core"
HEADER_DIR="$ROOT_DIR/Sources/CExplorerCore/include"
OUT_DIR="${1:-/Users/phile/Antigravity/PadExplorer/Frameworks}"
XCFRAMEWORK="$OUT_DIR/ExplorerCore.xcframework"

export PATH="$HOME/.cargo/bin:$PATH"
export IPHONEOS_DEPLOYMENT_TARGET=18.0

if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    echo "ERROR: iOS SDK not found. Install Xcode from the Mac App Store, then run:" >&2
    echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
    exit 1
fi

echo "==> Ensuring Rust iOS targets are installed..."
rustup target add aarch64-apple-ios aarch64-apple-ios-sim >/dev/null

echo "==> Building explorer_core for aarch64-apple-ios (device)..."
(cd "$RUST_DIR" && cargo build --release --target aarch64-apple-ios)

echo "==> Building explorer_core for aarch64-apple-ios-sim (simulator)..."
(cd "$RUST_DIR" && cargo build --release --target aarch64-apple-ios-sim)

mkdir -p "$OUT_DIR"
rm -rf "$XCFRAMEWORK"

echo "==> Packaging $XCFRAMEWORK..."
xcodebuild -create-xcframework \
    -library "$RUST_DIR/target/aarch64-apple-ios/release/libexplorer_core.a" \
    -headers "$HEADER_DIR" \
    -library "$RUST_DIR/target/aarch64-apple-ios-sim/release/libexplorer_core.a" \
    -headers "$HEADER_DIR" \
    -output "$XCFRAMEWORK"

echo "==> Done! Built $XCFRAMEWORK"
