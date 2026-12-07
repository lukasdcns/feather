#!/usr/bin/env bash
# Builds PlumeKit/PlumeFFI.xcframework (dynamic framework) from PlumeKit/rust.
# Slices: iOS device (arm64) and iOS simulator (arm64 + x86_64).
# Requires rustup (brew install rustup) and Xcode.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST="$ROOT/rust"
OUT="$ROOT/PlumeFFI.xcframework"
WORK="$RUST/target/xcframework"
MIN_IOS="16.0"
NAME="PlumeFFI"

export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"
export IPHONEOS_DEPLOYMENT_TARGET="$MIN_IOS"

TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios)
rustup target add "${TARGETS[@]}" >/dev/null

for t in "${TARGETS[@]}"; do
	echo "==> cargo build --target $t"
	(cd "$RUST" && cargo build --release --target "$t")
done

# make_framework <dylib> <dest dir> <platform name>
make_framework() {
	local dylib="$1" dest="$2" platform="$3"
	local fw="$dest/$NAME.framework"
	rm -rf "$fw" && mkdir -p "$fw/Headers" "$fw/Modules"
	cp "$dylib" "$fw/$NAME"
	install_name_tool -id "@rpath/$NAME.framework/$NAME" "$fw/$NAME"
	cp "$ROOT/include/plume_ffi.h" "$fw/Headers/"
	cp "$ROOT/include/module.modulemap" "$fw/Modules/"
	cat > "$fw/Info.plist" <<-PLIST
	<?xml version="1.0" encoding="UTF-8"?>
	<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
	<plist version="1.0">
	<dict>
		<key>CFBundleExecutable</key><string>$NAME</string>
		<key>CFBundleIdentifier</key><string>dev.feather.$NAME</string>
		<key>CFBundleName</key><string>$NAME</string>
		<key>CFBundlePackageType</key><string>FMWK</string>
		<key>CFBundleShortVersionString</key><string>0.1.0</string>
		<key>CFBundleVersion</key><string>1</string>
		<key>CFBundleSupportedPlatforms</key><array><string>$platform</string></array>
		<key>MinimumOSVersion</key><string>$MIN_IOS</string>
	</dict>
	</plist>
	PLIST
}

LIB="libplume_ffi.dylib"
rm -rf "$WORK" && mkdir -p "$WORK/ios" "$WORK/sim"

make_framework "$RUST/target/aarch64-apple-ios/release/$LIB" "$WORK/ios" iPhoneOS

lipo -create \
	"$RUST/target/aarch64-apple-ios-sim/release/$LIB" \
	"$RUST/target/x86_64-apple-ios/release/$LIB" \
	-output "$WORK/sim/$LIB"
make_framework "$WORK/sim/$LIB" "$WORK/sim" iPhoneSimulator

rm -rf "$OUT"
xcodebuild -create-xcframework \
	-framework "$WORK/ios/$NAME.framework" \
	-framework "$WORK/sim/$NAME.framework" \
	-output "$OUT"

echo "==> $OUT"
