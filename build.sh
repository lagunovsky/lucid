#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

# Use --debug flag for debug build
if [[ "$1" == "--debug" ]]; then
    echo "Building Lucid (debug)..."
    swift build -Xswiftc -DDEBUG
    BUILD_DIR=".build/debug"
else
    echo "Building Lucid..."
    swift build -c release
    BUILD_DIR=".build/release"
fi

echo "Creating app bundle..."
APP_DIR="$BUILD_DIR/Lucid.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# Copy executable
cp "$BUILD_DIR/Lucid" "$MACOS_DIR/Lucid"

# Copy Info.plist
cp Sources/Lucid/Resources/Info.plist "$CONTENTS_DIR/Info.plist"

# Create PkgInfo
echo -n "APPL????" > "$CONTENTS_DIR/PkgInfo"

# Copy helper and install scripts to Resources
cp "$BUILD_DIR/com.lucid.helper" "$RESOURCES_DIR/com.lucid.helper"
cp Resources/com.lucid.helper.plist "$RESOURCES_DIR/com.lucid.helper.plist"
cp Resources/install-helper.sh "$RESOURCES_DIR/install-helper.sh"
cp Resources/uninstall-helper.sh "$RESOURCES_DIR/uninstall-helper.sh"
chmod +x "$RESOURCES_DIR/install-helper.sh"
chmod +x "$RESOURCES_DIR/uninstall-helper.sh"

# Copy Credits for About panel
cp Sources/Lucid/Resources/Credits.rtf "$RESOURCES_DIR/Credits.rtf"

echo "Build complete: $APP_DIR"
echo ""
echo "To install the helper (required for sleep prevention):"
echo "  sudo ./Resources/install-helper.sh"
echo ""
echo "To run the app:"
echo "  open $APP_DIR"
