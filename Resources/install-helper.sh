#!/bin/bash
set -e

HELPER_NAME="com.lagunovsky.lucid.helper"
HELPER_PATH="/Library/PrivilegedHelperTools/$HELPER_NAME"
PLIST_PATH="/Library/LaunchDaemons/$HELPER_NAME.plist"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HELPER_BINARY="$SCRIPT_DIR/$HELPER_NAME"
APP_PATH="$(cd "$SCRIPT_DIR/../.." && pwd)"

if [ "$EUID" -ne 0 ]; then
    echo "Please run with sudo"
    exit 1
fi

if [ ! -f "$HELPER_BINARY" ]; then
    echo "Helper binary not found at $HELPER_BINARY"
    exit 1
fi

if [ -L "$HELPER_BINARY" ]; then
    echo "Helper binary is a symlink"
    exit 1
fi

if command -v codesign >/dev/null 2>&1; then
    app_team=$(codesign -dv --verbose=4 "$APP_PATH" 2>&1 | awk -F= '/^TeamIdentifier/ {print $2}')
    if [ -n "$app_team" ]; then
        helper_team=$(codesign -dv --verbose=4 "$HELPER_BINARY" 2>&1 | awk -F= '/^TeamIdentifier/ {print $2}')
        if [ -z "$helper_team" ]; then
            echo "Helper is unsigned while app is signed"
            exit 1
        fi
        if [ "$helper_team" != "$app_team" ]; then
            echo "Helper TeamIdentifier does not match app"
            exit 1
        fi
        if ! codesign --verify --deep --strict "$HELPER_BINARY" >/dev/null 2>&1; then
            echo "Helper signature verification failed"
            exit 1
        fi
    fi
fi

# Stop helper if running
if launchctl list | grep -q "$HELPER_NAME"; then
    echo "Stopping existing helper..."
    launchctl bootout system/"$HELPER_NAME" 2>/dev/null || true
fi

# Copy binary (from same directory as script - Resources folder)
echo "Installing helper binary..."
mkdir -p /Library/PrivilegedHelperTools
cp "$HELPER_BINARY" "$HELPER_PATH"
chown root:wheel "$HELPER_PATH"
chmod 544 "$HELPER_PATH"

# Copy plist
echo "Installing launchd plist..."
cp "$SCRIPT_DIR/$HELPER_NAME.plist" "$PLIST_PATH"
chown root:wheel "$PLIST_PATH"
chmod 644 "$PLIST_PATH"

# Start helper
echo "Starting helper..."
launchctl bootstrap system "$PLIST_PATH"

echo "Helper installed successfully!"
