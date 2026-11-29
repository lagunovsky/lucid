#!/bin/bash
set -e

# Runs as root: don't let a user's PATH (e.g. GNU coreutils) pick the tools
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

HELPER_NAME="com.lagunovsky.lucid.helper"
HELPER_PATH="/Library/PrivilegedHelperTools/$HELPER_NAME"
PLIST_PATH="/Library/LaunchDaemons/$HELPER_NAME.plist"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HELPER_BINARY="$SCRIPT_DIR/$HELPER_NAME"
APP_PATH="$(cd "$SCRIPT_DIR/../.." && pwd)"

if [ "$EUID" -ne 0 ]; then
    echo "Please run with sudo" >&2
    exit 1
fi

if [ ! -f "$HELPER_BINARY" ]; then
    echo "Helper binary not found at $HELPER_BINARY" >&2
    exit 1
fi

if [ -L "$HELPER_BINARY" ]; then
    echo "Helper binary is a symlink" >&2
    exit 1
fi

if command -v codesign >/dev/null 2>&1; then
    app_team=$(codesign -dv --verbose=4 "$APP_PATH" 2>&1 | awk -F= '/^TeamIdentifier/ {print $2}')
    if [ -n "$app_team" ] && [ "$app_team" != "not set" ]; then
        helper_team=$(codesign -dv --verbose=4 "$HELPER_BINARY" 2>&1 | awk -F= '/^TeamIdentifier/ {print $2}')
        if [ -z "$helper_team" ] || [ "$helper_team" = "not set" ]; then
            echo "Helper is unsigned while app is signed" >&2
            exit 1
        fi
        if [ "$helper_team" != "$app_team" ]; then
            echo "Helper TeamIdentifier does not match app" >&2
            exit 1
        fi
        if ! codesign --verify --strict "$HELPER_BINARY" >/dev/null 2>&1; then
            echo "Helper signature verification failed" >&2
            exit 1
        fi
    fi
fi

# Stop helper if running. Bootstrapping while the old job is still being torn down
# fails with "Bootstrap failed: 5: Input/output error", so wait for it to go away.
if launchctl print system/"$HELPER_NAME" >/dev/null 2>&1; then
    echo "Stopping existing helper..."
    launchctl bootout system/"$HELPER_NAME" 2>/dev/null || true
    for _ in {1..50}; do
        launchctl print system/"$HELPER_NAME" >/dev/null 2>&1 || break
        sleep 0.1
    done
    # The old helper was killed without a chance to clean up. If the rest of the install fails,
    # don't leave the Mac unable to sleep; the app re-applies its state after reconnecting.
    pmset -a disablesleep 0 || true
fi

# -X: don't carry extended attributes (quarantine) into system locations
echo "Installing helper binary..."
mkdir -p /Library/PrivilegedHelperTools
cp -X "$HELPER_BINARY" "$HELPER_PATH"
chown root:wheel "$HELPER_PATH"
chmod 544 "$HELPER_PATH"

# The helper removes itself at boot if the app is gone; tell it where the app lives.
echo "Installing launchd plist..."
cp -X "$SCRIPT_DIR/$HELPER_NAME.plist" "$PLIST_PATH"
plutil -insert ProgramArguments -array "$PLIST_PATH"
plutil -insert ProgramArguments.0 -string "$HELPER_PATH" "$PLIST_PATH"
plutil -insert ProgramArguments.1 -string "--app-path" "$PLIST_PATH"
plutil -insert ProgramArguments.2 -string "$APP_PATH" "$PLIST_PATH"
chown root:wheel "$PLIST_PATH"
chmod 644 "$PLIST_PATH"

echo "Starting helper..."
launchctl bootstrap system "$PLIST_PATH"

echo "Helper installed successfully!"
