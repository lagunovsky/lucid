# Changelog

## 1.2.0 — 2026-12-07

- Added: automatic updates. Lucid checks for a new version once a day and installs it in place; **Check for Updates…** in the panel checks right away. Versions up to 1.1.0 can't update themselves, so this one has to be installed by hand

## 1.1.0 — 2026-12-07

- Fixed: when a timer, battery rule or charger disconnect turned Lucid off with the lid already closed, the Mac kept running. It now goes to sleep, as closing the lid would have done
- Added: Overheat protection. With the lid closed and no external display, Lucid lets the Mac sleep if macOS reports sustained overheating (critical for two minutes, serious for ten). On by default
- Fixed: ⌘W and ⌘Q didn't work in the About window since 1.0.3

## 1.0.3 — 2026-12-07

- Fixed: an empty "Lucid Settings" window could open after a restart

## 1.0.2 — 2026-12-05

- Fixed: the Mac could still sleep with the lid closed if another app (such as a cleanup tool with a keep-awake feature) reset the system sleep setting while Lucid was on. Lucid now notices and sets it again

## 1.0.1 — 2026-11-30

- Fixed: the screen could stay dark after opening the lid if the charger had been plugged in a moment earlier
- Lucid and its helper now keep state changes in the system log, so `log show` can explain what happened after the fact

## 1.0.0 — 2026-11-29

First public release.

- Keeps the Mac awake with the lid closed, on battery or plugged in
- Turns the built-in screen off while the lid is closed
- Timers from 15 minutes to 12 hours
- Lets the Mac sleep at low battery, and at critical battery even while charging
- Restores normal sleep if Lucid quits or crashes
- Starts on charger connect, stops on disconnect, launches at login
- Signed and notarized disk image
