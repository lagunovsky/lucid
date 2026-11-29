# How Lucid works

## Why a privileged helper

macOS gives apps power assertions (`IOPMAssertion`, `caffeinate`) to prevent idle sleep. They don't cover closing the lid: unless an external display, power and an input device are connected (clamshell mode), the Mac sleeps as soon as the lid closes. The setting that does cover it is `pmset -a disablesleep 1`, and changing it requires root.

So Lucid comes with a small helper, `com.lagunovsky.lucid.helper`, that runs as a LaunchDaemon and executes a fixed set of `pmset` commands when the app asks over XPC:

- `pmset -a disablesleep 1` / `0` — prevent or allow sleep
- `pmset displaysleepnow` — turn the display off
- `pmset -g` — read the current state

That is all it can do. The app sends no command strings or paths, only which of these to run.

Installed files:

- `/Library/PrivilegedHelperTools/com.lagunovsky.lucid.helper`
- `/Library/LaunchDaemons/com.lagunovsky.lucid.helper.plist`

## Fail-safe

`disablesleep` is a persistent system setting: on its own it would survive a crash or a reboot and leave the Mac unable to sleep. Lucid ties it to the app's lifetime instead. The helper keeps sleep disabled only while a connected copy of Lucid asks for it:

- When the app quits, it turns sleep back on.
- When the app's XPC connection drops, the helper forgets its request, which also covers a crash, force quit or `kill -9`.
- On every start, including at boot, the helper turns sleep back on before accepting connections.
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

When a rule triggers, Lucid turns itself off. It doesn't force the Mac to sleep; the normal idle and lid-close behavior takes over.

## Security

- The helper accepts XPC messages only from an app with the bundle ID `com.lagunovsky.lucid`, signed by the same Apple Developer team as the helper. The system checks this for every message (`setCodeSigningRequirement`), not by looking up the sender's PID.
- The team is read from the helper's own signature at runtime, so a fork signed by another team works with its own helper.
- Installation runs `install-helper.sh` from the app bundle behind the standard administrator prompt. The script checks that the bundled helper is signed by the same team as the app before copying it.
- Debug builds (`./build.sh --debug`) skip the client check. Don't install them on a Mac you share.

## Cleanup

`install-helper.sh` records where the app was installed from. On every start the helper looks for the app at that path, in `/Applications` and via Spotlight. If the app is gone, the helper deletes its files and unloads itself.

To remove the helper by hand:

```bash
sudo launchctl bootout system/com.lagunovsky.lucid.helper
sudo rm /Library/PrivilegedHelperTools/com.lagunovsky.lucid.helper \
        /Library/LaunchDaemons/com.lagunovsky.lucid.helper.plist
sudo pmset -a disablesleep 0
```
