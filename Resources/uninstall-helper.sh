#!/bin/bash
set -e

HELPER_NAME="com.lagunovsky.lucid.helper"
HELPER_PATH="/Library/PrivilegedHelperTools/$HELPER_NAME"
PLIST_PATH="/Library/LaunchDaemons/$HELPER_NAME.plist"

if [ "$EUID" -ne 0 ]; then
    echo "Please run with sudo"
    exit 1
fi

# Restore sleep
echo "Restoring system sleep..."
pmset -a disablesleep 0 2>/dev/null || true

# Stop helper
if launchctl list | grep -q "$HELPER_NAME"; then
    echo "Stopping helper..."
    launchctl bootout system/"$HELPER_NAME" 2>/dev/null || true
fi

# Remove files
echo "Removing helper files..."
rm -f "$HELPER_PATH"
rm -f "$PLIST_PATH"

echo "Helper uninstalled successfully!"
