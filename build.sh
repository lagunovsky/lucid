#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

CLEAN=false
INSTALL=false
RUN=false
DEBUG=false
SKIP_HELPER=false
SIGN_ID=""

usage() {
    cat <<EOF
Usage: $0 [--debug] [--clean] [--install] [--run] [--skip-helper] [--sign-id=ID]

  --debug         Debug build (skips client signature verification in helper)
  --clean         Wipe .build before building
  --install       Copy app to /Applications and (re)install privileged helper (sudo)
  --skip-helper   With --install, only replace the app, leave helper alone
  --run           Launch the app after build (or after install if --install)
  --sign-id=ID    Codesign identity (CN or SHA-1). Default: first
                  "Developer ID Application" identity. Required for release
                  builds — helper rejects XPC without a Team ID match.
EOF
}

for arg in "$@"; do
    case "$arg" in
        --clean) CLEAN=true ;;
        --install) INSTALL=true ;;
        --run) RUN=true ;;
        --debug) DEBUG=true ;;
        --skip-helper) SKIP_HELPER=true ;;
        --sign-id=*) SIGN_ID="${arg#--sign-id=}" ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown flag: $arg"; usage; exit 1 ;;
    esac
done

if $CLEAN; then
    echo "Cleaning .build..."
    rm -rf .build
fi

if $DEBUG; then
    echo "Building Lucid (debug)..."
    swift build -Xswiftc -DDEBUG
    BUILD_DIR=".build/debug"
else
    echo "Building Lucid (release)..."
    swift build -c release
    BUILD_DIR=".build/release"
fi

APP_DIR="$BUILD_DIR/Lucid.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Assembling app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BUILD_DIR/Lucid" "$MACOS_DIR/Lucid"
cp Sources/Lucid/Resources/Info.plist "$CONTENTS_DIR/Info.plist"
cp Sources/Lucid/Resources/Credits.rtf "$RESOURCES_DIR/Credits.rtf"
cp Sources/Lucid/Resources/AppIcon.icns "$RESOURCES_DIR/AppIcon.icns"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

cp "$BUILD_DIR/com.lagunovsky.lucid.helper" "$RESOURCES_DIR/com.lagunovsky.lucid.helper"
cp Resources/com.lagunovsky.lucid.helper.plist "$RESOURCES_DIR/com.lagunovsky.lucid.helper.plist"
cp Resources/install-helper.sh "$RESOURCES_DIR/install-helper.sh"
cp Resources/uninstall-helper.sh "$RESOURCES_DIR/uninstall-helper.sh"
chmod +x "$RESOURCES_DIR/install-helper.sh" "$RESOURCES_DIR/uninstall-helper.sh"

# Codesigning. Release builds NEED a real Team ID — the helper only accepts clients
# signed by its own team, and adhoc/linker-signed binaries don't carry one.
# Debug builds skip the check, so adhoc is fine there.
if ! $DEBUG; then
    if [[ -z "$SIGN_ID" ]]; then
        SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null \
            | grep "Developer ID Application" \
            | head -1 \
            | sed 's/.*"\(.*\)".*/\1/')
    fi

    if [[ -z "$SIGN_ID" ]]; then
        cat <<EOF
Error: no signing identity found for release build.
The privileged helper rejects XPC from clients without a matching Team ID.
Options:
  - Install a Developer ID Application cert in Keychain, or pass --sign-id=ID
  - Or build with --debug (skips the Team ID check)
EOF
        exit 1
    fi

    echo "Signing helper and app with: $SIGN_ID"
    codesign --force --sign "$SIGN_ID" --timestamp=none \
        --identifier "com.lagunovsky.lucid.helper" \
        "$RESOURCES_DIR/com.lagunovsky.lucid.helper"
    codesign --force --sign "$SIGN_ID" --timestamp=none \
        "$MACOS_DIR/Lucid"
    codesign --force --sign "$SIGN_ID" --timestamp=none \
        "$APP_DIR"
fi

echo "Build complete: $APP_DIR"

if $INSTALL; then
    APP_DST="/Applications/Lucid.app"

    if pgrep -x Lucid >/dev/null; then
        echo "Quitting running Lucid..."
        killall Lucid 2>/dev/null || true
        # Wait briefly for process exit
        for _ in 1 2 3 4 5; do
            pgrep -x Lucid >/dev/null || break
            sleep 0.3
        done
    fi

    echo "Caching sudo credentials..."
    sudo -v

    echo "Installing $APP_DST..."
    sudo rm -rf "$APP_DST"
    sudo ditto "$APP_DIR" "$APP_DST"

    if $SKIP_HELPER; then
        echo "Skipping helper install (--skip-helper)"
    else
        echo "Installing privileged helper..."
        sudo "$APP_DST/Contents/Resources/install-helper.sh"
    fi
fi

if $RUN; then
    if $INSTALL; then
        open "/Applications/Lucid.app"
    else
        open "$APP_DIR"
    fi
fi
