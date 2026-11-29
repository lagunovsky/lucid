# Development

Lucid is a Swift package with no dependencies. You need macOS 13 or later and Xcode 15 or later (Swift 5.9).

## Building

```bash
./build.sh                  # release build, signed
./build.sh --debug          # debug build; the helper skips client verification
./build.sh --install --run  # build, copy to /Applications, restart the helper (sudo), launch
```

| Flag | Meaning |
|---|---|
| `--debug` | Debug build. The helper accepts any client |
| `--clean` | Wipe `.build` first |
| `--install` | Copy the app to `/Applications` and restart the helper if it's running (asks for sudo) |
| `--run` | Launch the app after building or installing |
| `--sign-id=ID` | Signing identity (name or SHA-1). Default: the first `Developer ID Application` identity in the keychain |

Builds are always signed: `SMAppService` launches the helper only from a signed bundle, and in release builds the helper accepts only clients signed by its own team. Without an identity, debug builds fall back to ad-hoc signing, and macOS may refuse to run the helper. The app bundle ends up in `.build/release/Lucid.app` (or `.build/debug/Lucid.app`).

Test the helper from `/Applications/Lucid.app` (`--install`): the registration belongs to the bundle it was made from, and two copies with the same bundle ID confuse it.

## Layout

| Path | Contents |
|---|---|
| `Sources/Lucid` | The menu bar app |
| `Sources/Lucid/Services/SleepManager.swift` | Main logic: activation, timers, battery rules, display sleep |
| `Sources/Lucid/Services/HelperClient.swift` | XPC client, helper registration via `SMAppService` |
| `Sources/LucidHelper` | The privileged helper |
| `Sources/Shared` | XPC protocol and constants shared by the app and the helper |
| `Resources` | The helper's launchd plist, copied to `Contents/Library/LaunchDaemons` |
| `scripts/build-icon.sh` | Builds `AppIcon.icns` from the Icon Composer export |

## Working on the helper

- Bump `HelperConstants.helperVersion` in `Sources/Shared/Constants.swift` whenever the helper's code or the XPC protocol changes. On a mismatch the app asks the running helper to quit, so the bundled one takes over.
- `./build.sh --install` restarts the helper, so it picks up the new binary even without a version bump.
- Logs from both the app and the helper:

  ```bash
  log stream --predicate 'subsystem BEGINSWITH "com.lagunovsky.lucid"'
  ```

- Check the sleep flag directly: `pmset -g | grep SleepDisabled`.

## App icon

`Sources/Lucid/Resources/Lucid.icon` is the Icon Composer source. Export it as a 1024×1024 PNG to `Sources/Lucid/Resources/AppIcon-master.png`, then run `./scripts/build-icon.sh`.
