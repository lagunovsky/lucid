#!/bin/bash
set -e

HELPER_NAME="com.lucid.helper"
HELPER_PATH="/Library/PrivilegedHelperTools/$HELPER_NAME"
PLIST_PATH="/Library/LaunchDaemons/$HELPER_NAME.plist"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ "$EUID" -ne 0 ]; then
    echo "Please run with sudo"
    exit 1
fi

# Stop helper if running
if launchctl list | grep -q "$HELPER_NAME"; then
    echo "Stopping existing helper..."
    launchctl bootout system/"$HELPER_NAME" 2>/dev/null || true
fi

# Copy binary (from same directory as script - Resources folder)
echo "Installing helper binary..."
mkdir -p /Library/PrivilegedHelperTools
cp "$SCRIPT_DIR/$HELPER_NAME" "$HELPER_PATH"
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
