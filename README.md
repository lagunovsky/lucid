<p align="center">
  <img src="Sources/Lucid/Resources/AppIcon-master.png" width="80" height="80" alt="Lucid icon">
</p>

<h1 align="center">Lucid</h1>

<p align="center">Keep your Mac awake — even with the lid closed.</p>

<p align="center">
  <a href="https://github.com/lagunovsky/lucid/releases/latest"><img src="https://img.shields.io/github/v/release/lagunovsky/lucid" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-blue" alt="macOS 13+">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/lagunovsky/lucid" alt="MIT license"></a>
</p>

<img src="docs/images/panel.png" align="right" width="319" alt="Lucid menu bar panel">

Lucid is a tiny menu bar app that stops your Mac from sleeping. Close the lid and your download, build or SSH session keeps running — no external display or charger required.

Most keep-awake apps rely on power assertions, the same mechanism `caffeinate` uses. macOS honors them only while the lid is open: close it without an external display and the Mac sleeps anyway. Lucid flips the system-wide switch instead, and turns the built-in screen off so a closed laptop doesn't run hot.

- **Closed-lid mode** — stays awake with the lid shut, on battery or plugged in
- **Screen off when closed** — the built-in display goes dark as soon as you close the lid
- **Timers** — 15 minutes to 12 hours, or until you turn it off
- **Battery guard** — lets the Mac sleep at low battery, and at critical battery even while charging
- **Overheat protection** — lets the Mac sleep if it overheats with the lid closed
- **Fail-safe** — if Lucid quits or crashes, normal sleep comes back on its own
- **Power-aware** — start when the charger is connected, stop when it's disconnected, launch at login

<br clear="right">

## Install

1. Download the disk image from the [latest release](https://github.com/lagunovsky/lucid/releases/latest), open it and drag Lucid to Applications.
2. Open it — the ∞ icon appears in the menu bar.
3. Click the icon and choose **Install Helper…**. macOS opens System Settings → Login Items: turn on Lucid under "Allow in the Background". This is needed only once.

Requires macOS 13 Ventura or later.

A closed MacBook runs warmer than an open one. Keep it on a hard surface, not in a bag or under a blanket, while Lucid keeps it awake.

## Usage

| Action | Result |
|---|---|
| Click | Open the panel: status, duration, settings |
| Right-click | Turn sleep prevention on or off |
| Option-click | Panel with helper status and **Uninstall Helper…** |

A red dot on the icon means the helper isn't installed or isn't allowed in System Settings yet.

## Uninstall

Option-click the menu bar icon, choose **Uninstall Helper…**, then move Lucid to the Trash. The helper lives inside the app, so nothing is left behind in system folders.

## Learn more

- [How it works](docs/how-it-works.md) — the helper, the fail-safe, battery rules, security
- [Development](docs/development.md) — building from source and working on the helper

## License

[MIT](LICENSE)
