#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

HELPER_NAME="com.lagunovsky.lucid.helper"

CLEAN=false
INSTALL=false
RUN=false
DEBUG=false
DIST=false
SIGN_ID=""
VERSION=""
BUILD_NUMBER=""

usage() {
    cat <<EOF
Usage: $0 [--debug] [--dist] [--clean] [--install] [--run] [--sign-id=ID]
          [--version=X.Y.Z] [--build-number=N]

  --debug           Debug build (helper skips client signature verification)
  --dist            Distribution build: universal (arm64 + x86_64), secure timestamp
                    for notarization
  --clean           Wipe .build before building
  --install         Copy app to /Applications and restart a running helper (sudo)
  --run             Launch the app after build (or after install if --install)
  --sign-id=ID      Codesign identity (CN or SHA-1). Default: first
                    "Developer ID Application" identity.
  --version=X.Y.Z   CFBundleShortVersionString of the bundle
  --build-number=N  CFBundleVersion of the bundle
EOF
}

for arg in "$@"; do
    case "$arg" in
        --clean) CLEAN=true ;;
        --install) INSTALL=true ;;
        --run) RUN=true ;;
        --debug) DEBUG=true ;;
        --dist) DIST=true ;;
        --sign-id=*) SIGN_ID="${arg#--sign-id=}" ;;
        --version=*) VERSION="${arg#--version=}" ;;
        --build-number=*) BUILD_NUMBER="${arg#--build-number=}" ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown flag: $arg"; usage; exit 1 ;;
    esac
done

if $DIST && $DEBUG; then
    echo "Error: --dist and --debug can't be combined"
    exit 1
fi

if $CLEAN; then
    echo "Cleaning .build..."
    rm -rf .build
fi

if $DEBUG; then
    SWIFT_ARGS=(-c debug -Xswiftc -DDEBUG)
else
    SWIFT_ARGS=(-c release)
fi
if $DIST; then
    SWIFT_ARGS+=(--arch arm64 --arch x86_64)
fi

echo "Building Lucid (${SWIFT_ARGS[*]})..."
swift build "${SWIFT_ARGS[@]}"
BUILD_DIR="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)"

APP_DIR="$BUILD_DIR/Lucid.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
DAEMONS_DIR="$CONTENTS_DIR/Library/LaunchDaemons"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"

echo "Assembling app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$DAEMONS_DIR" "$FRAMEWORKS_DIR"

cp "$BUILD_DIR/Lucid" "$MACOS_DIR/Lucid"
cp "$BUILD_DIR/$HELPER_NAME" "$MACOS_DIR/$HELPER_NAME"
cp "Resources/$HELPER_NAME.plist" "$DAEMONS_DIR/$HELPER_NAME.plist"
ditto "$BUILD_DIR/Sparkle.framework" "$FRAMEWORKS_DIR/Sparkle.framework"
cp Sources/Lucid/Resources/Info.plist "$CONTENTS_DIR/Info.plist"
cp Sources/Lucid/Resources/Credits.rtf "$RESOURCES_DIR/Credits.rtf"
cp Sources/Lucid/Resources/AppIcon.icns "$RESOURCES_DIR/AppIcon.icns"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"
if [[ -n "$VERSION" ]]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$CONTENTS_DIR/Info.plist"
fi
if [[ -n "$BUILD_NUMBER" ]]; then
    plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$CONTENTS_DIR/Info.plist"
fi
# Readable by everyone regardless of the umask the sources were created with
chmod -R u+rwX,go+rX "$APP_DIR"

# Codesigning. SMAppService launches the helper only from a signed bundle, and the helper
# accepts only clients signed by its own team, so debug builds are signed too.
if [[ -z "$SIGN_ID" ]]; then
    SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null \
        | grep "Developer ID Application" \
        | head -1 \
        | sed 's/.*"\(.*\)".*/\1/')
fi

if [[ -z "$SIGN_ID" ]]; then
    if $DEBUG; then
        echo "Warning: no signing identity found, signing ad-hoc. macOS may refuse to run the helper."
        SIGN_ID="-"
    else
        echo "Error: no signing identity found. Install a Developer ID Application certificate or pass --sign-id=ID."
        exit 1
    fi
fi

# Notarization requires a secure timestamp; local builds skip the round trip to Apple
if $DIST; then
    TIMESTAMP="--timestamp"
else
    TIMESTAMP="--timestamp=none"
fi

echo "Signing with: $SIGN_ID"
sign() {
    codesign --force --sign "$SIGN_ID" --options runtime "$TIMESTAMP" "$@"
}
# Inside out, as Sparkle's documentation lists it; the Downloader keeps its own entitlements
SPARKLE="$FRAMEWORKS_DIR/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$FRAMEWORKS_DIR/Sparkle.framework"
sign --identifier "$HELPER_NAME" "$MACOS_DIR/$HELPER_NAME"
sign "$APP_DIR"

echo "Build complete: $APP_DIR"

if $INSTALL; then
    APP_DST="/Applications/Lucid.app"

    if pgrep -x Lucid >/dev/null; then
        echo "Quitting running Lucid..."
        killall Lucid 2>/dev/null || true
        for _ in 1 2 3 4 5; do
            pgrep -x Lucid >/dev/null || break
            sleep 0.3
        done
    fi

    echo "Installing $APP_DST..."
    # Older builds were installed root-owned; ask for sudo only then
    rm -rf "$APP_DST" 2>/dev/null || sudo rm -rf "$APP_DST"
    ditto "$APP_DIR" "$APP_DST"

    # A running helper keeps executing its old binary until it is restarted
    if launchctl print system/"$HELPER_NAME" >/dev/null 2>&1; then
        echo "Restarting helper..."
        sudo launchctl kickstart -k system/"$HELPER_NAME"
    fi
fi

if $RUN; then
    if $INSTALL; then
        open "/Applications/Lucid.app"
    else
        open "$APP_DIR"
    fi
fi
