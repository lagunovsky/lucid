# How Lucid works

## Why a privileged helper

macOS gives apps power assertions (`IOPMAssertion`, `caffeinate`) to prevent idle sleep. They don't cover closing the lid: unless an external display, power and an input device are connected (clamshell mode), the Mac sleeps as soon as the lid closes. The setting that does cover it is `pmset -a disablesleep 1`, and changing it requires root.

So Lucid comes with a small helper, `com.lagunovsky.lucid.helper`, that runs as a root LaunchDaemon and executes a fixed set of `pmset` commands when the app asks over XPC:

- `pmset -a disablesleep 1` / `0` — prevent or allow sleep
- `pmset displaysleepnow` — turn the display off
- `pmset -g` — read the current state

That is all it can do. The app sends no command strings or paths, only which of these to run.

The helper ships inside the app bundle (`Contents/MacOS`, with its launchd plist in `Contents/Library/LaunchDaemons`) and is registered through Apple's `SMAppService`. Nothing is copied into system folders and Lucid never asks for your password itself: you allow it once in System Settings → General → Login Items & Extensions. Turning it off there, or choosing **Uninstall Helper…** in Lucid, stops the helper.

## Fail-safe

`disablesleep` is a persistent system setting: on its own it would survive a crash or a reboot and leave the Mac unable to sleep. Lucid ties it to the app's lifetime instead. The helper keeps sleep disabled only while a connected copy of Lucid asks for it:

- When the app quits, it turns sleep back on.
- When the app's XPC connection drops, the helper forgets its request, which also covers a crash, force quit or `kill -9`.
- On every start, including at boot, the helper turns sleep back on before accepting connections.
- When launchd stops the helper (you turn it off in System Settings, uninstall it, or shut down), it turns sleep back on first.
- If the helper restarts while Lucid is active, the app re-applies its state after reconnecting.

Whenever Lucid isn't running, your Mac sleeps normally.

## Lid and display

| Lid | External display | Result |
|---|---|---|
| Open | — | Awake, screen on |
| Closed | Connected | Awake, external display keeps working |
| Closed | None | Awake, built-in screen turned off with `pmset displaysleepnow` |

Lucid learns about changes from the system rather than polling: IOKit clamshell notifications for the lid, CoreGraphics reconfiguration callbacks for displays, IOKit power source notifications for power and battery.

## Battery rules

While active, Lucid checks the battery every 30 seconds:

- **Low** (default 20%, adjustable 10–50%) — sleep is allowed when running on battery.
- **Critical** (default 5%, adjustable 1–10%) — sleep is allowed even while charging.

When a rule triggers, Lucid turns itself off. With the lid open, the normal idle sleep takes over. With the lid closed and no external display, Lucid puts the Mac to sleep right away: macOS decides on clamshell sleep only at the moment the lid closes, so on its own it would keep running. The same goes for a timer running out and for **Stop on power disconnect**.

## Heat

A closed lid traps heat: the keyboard deck no longer sheds it, and a fanless MacBook Air has nothing else to cool it. Inside a bag it gets worse quickly.

Lucid doesn't read temperature sensors, which differ on every Mac model. It follows the thermal state macOS itself reports (`ProcessInfo.thermalState`), the same signal the system uses to throttle. With the lid closed and no external display, Lucid turns itself off and lets the Mac sleep when that state stays critical for two minutes, or serious for ten. A short load spike that the fans catch up with doesn't count, and neither does a brief dip while macOS throttles: the count restarts only after two minutes of cooler running. With the lid open, or in clamshell mode with an external display, someone is at the Mac and can see what is going on, so Lucid leaves it alone.

The rule is on by default; turn off **Overheat protection** if you manage cooling yourself, for example with a fan control app.

## Security

- The helper accepts XPC messages only from an app with the bundle ID `com.lagunovsky.lucid`, signed by the same Apple Developer team as the helper. The system checks this for every message (`setCodeSigningRequirement`), not by looking up the sender's PID.
- The team is read from the helper's own signature at runtime, so a fork signed by another team works with its own helper.
- No shell scripts run as root: the helper binary is part of the signed app bundle and runs only after you allow it in System Settings.
- Debug builds (`./build.sh --debug`) skip the client check. Don't install them on a Mac you share.

## Updates

Lucid updates itself with [Sparkle](https://sparkle-project.org). Once a day it reads `appcast.xml` from the latest GitHub release; when that lists a newer build, it offers to download the disk image, checks its EdDSA signature against the public key built into the app, and replaces itself. **Check for Updates…** in the panel checks right away.

After you replace Lucid with a newer version, the helper from the previous version may still be running. The app compares versions when it connects; on a mismatch it asks the old helper to quit, and launchd starts the new one from the updated bundle.
