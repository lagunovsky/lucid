# Lucid

macOS menu bar app to prevent system sleep.

## Why Lucid?

Sandboxed apps cannot execute `pmset` - the only reliable way to prevent sleep with the lid closed. Lucid uses a privileged helper tool to bypass this limitation, allowing your Mac to stay awake with the lid closed and display off.

## Features

- Prevent system sleep while keeping display management working
- Automatically turn off display when lid is closed (if no external monitor)
- Timer-based activation (15 min to 12 hours, or indefinite)
- Battery protection: auto-disable at low/critical battery levels
- Launch at login
- Activate automatically when power is connected

## Requirements

- macOS 13.0+
- Privileged Helper Tool (installed via app)

## Build

```bash
# Release build
./build.sh

# Debug build (skips code signature verification)
./build.sh --debug
```

## Install

1. Build the app
2. Copy `Lucid.app` to `/Applications`
3. Launch the app
4. Click "Install Helper" and enter admin password

## Usage

- **Left click** on menu bar icon: Open settings panel
- **Right click**: Toggle sleep prevention
- **Ctrl+click**: Open panel with advanced options

## Uninstall

1. Ctrl+click on menu bar icon
2. Click "Uninstall Helper"
3. Delete `Lucid.app`

## How it works

Lucid uses a privileged helper tool to run `pmset -a disablesleep 1/0`. The helper communicates with the main app via XPC.

When the lid is closed and no external display is connected, Lucid runs `pmset displaysleepnow` to turn off the built-in display while keeping the system awake.

## Security

The privileged helper only executes hardcoded `pmset` commands — no arbitrary code execution is possible.

In release builds, the helper verifies that connecting clients are signed with the same Team ID. Debug builds (`./build.sh --debug`) skip this verification for local development.

For production use, sign the app with your Apple Developer certificate.
