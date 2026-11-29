#!/bin/bash
set -e

# Runs as root: don't let a user's PATH (e.g. GNU coreutils) pick the tools
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

HELPER_NAME="com.lagunovsky.lucid.helper"
HELPER_PATH="/Library/PrivilegedHelperTools/$HELPER_NAME"
PLIST_PATH="/Library/LaunchDaemons/$HELPER_NAME.plist"

if [ "$EUID" -ne 0 ]; then
    echo "Please run with sudo" >&2
    exit 1
fi

echo "Restoring system sleep..."
pmset -a disablesleep 0 2>/dev/null || true

if launchctl print system/"$HELPER_NAME" >/dev/null 2>&1; then
    echo "Stopping helper..."
    launchctl bootout system/"$HELPER_NAME" 2>/dev/null || true
fi

echo "Removing helper files..."
rm -f "$HELPER_PATH" "$PLIST_PATH"

echo "Helper uninstalled successfully!"
