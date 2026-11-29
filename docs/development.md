# Development

Lucid is a Swift package with no dependencies. You need macOS 13 or later and Xcode 15 or later (Swift 5.9).

## Building

```bash
./build.sh                  # release build, signed
./build.sh --debug          # debug build, unsigned; the helper skips client verification
./build.sh --install --run  # build, copy to /Applications, reinstall the helper (sudo), launch
```

| Flag | Meaning |
|---|---|
| `--debug` | Debug build. The helper accepts any client, so signing isn't needed |
| `--clean` | Wipe `.build` first |
| `--install` | Copy the app to `/Applications` and reinstall the helper (asks for sudo) |
| `--skip-helper` | With `--install`, replace only the app |
| `--run` | Launch the app after building or installing |
| `--sign-id=ID` | Signing identity (name or SHA-1). Default: the first `Developer ID Application` identity in the keychain |

Release builds must be signed: the helper accepts only clients signed by its own team, and unsigned or ad-hoc builds have no team. The app bundle ends up in `.build/release/Lucid.app` (or `.build/debug/Lucid.app`).

## Layout

| Path | Contents |
|---|---|
| `Sources/Lucid` | The menu bar app |
| `Sources/Lucid/Services/SleepManager.swift` | Main logic: activation, timers, battery rules, display sleep |
| `Sources/Lucid/Services/HelperClient.swift` | XPC client, helper install and uninstall |
| `Sources/LucidHelper` | The privileged helper |
| `Sources/Shared` | XPC protocol and constants shared by the app and the helper |
| `Resources` | Install and uninstall scripts, the launchd plist |
| `scripts/build-icon.sh` | Builds `AppIcon.icns` from the Icon Composer export |

## Working on the helper

- Bump `HelperConstants.helperVersion` in `Sources/Shared/Constants.swift` whenever the helper's code or the XPC protocol changes. The app compares it with the installed helper and offers **Update Helper…** when they differ.
- `./build.sh --install` reinstalls the helper together with the app.
- Logs from both the app and the helper:

  ```bash
  log stream --predicate 'subsystem BEGINSWITH "com.lagunovsky.lucid"'
  ```

- Check the sleep flag directly: `pmset -g | grep SleepDisabled`.

## App icon

`Sources/Lucid/Resources/Lucid.icon` is the Icon Composer source. Export it as a 1024×1024 PNG to `Sources/Lucid/Resources/AppIcon-master.png`, then run `./scripts/build-icon.sh`.
