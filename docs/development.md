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

## Releasing

Pushing a tag `vX.Y.Z` runs [`.github/workflows/release.yml`](../.github/workflows/release.yml): it builds a universal binary, signs it with Developer ID, notarizes and staples it, and publishes `Lucid-X.Y.Z.dmg` as a GitHub release, with the `## X.Y.Z` section of [`CHANGELOG.md`](../CHANGELOG.md) as release notes, so add that section before tagging. It also signs the disk image for Sparkle and attaches `appcast.xml`, which installed copies read to find the update. The build number is the commit count, and it is what Sparkle compares.

```bash
git tag v1.0.0
git push origin v1.0.0
```

The workflow needs these repository secrets:

| Secret | Value |
|---|---|
| `DEVELOPER_ID_P12_BASE64` | The Developer ID Application certificate with its private key, exported as `.p12` and base64-encoded |
| `DEVELOPER_ID_P12_PASSWORD` | The password chosen when exporting the `.p12` |
| `NOTARY_KEY_P8_BASE64` | An App Store Connect API key (`.p8`, Developer role), base64-encoded |
| `NOTARY_KEY_ID` | The key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the list of keys |
| `SPARKLE_ED_PRIVATE_KEY` | Sparkle's EdDSA private key, as `generate_keys -x` exports it |
| `HOMEBREW_TAP_TOKEN` | Optional. A fine-grained token with Contents read and write on `lagunovsky/homebrew-apps`; with it the workflow points the Homebrew cask at the new release |

The Sparkle key pair was created with `.build/artifacts/sparkle/Sparkle/bin/generate_keys` and lives in the login keychain; its public half is `SUPublicEDKey` in `Info.plist`. Losing the private key means installed copies can't be updated any more, so keep a backup.

To release from your own Mac instead, save notarization credentials once and run the same script:

```bash
xcrun notarytool store-credentials lucid --key AuthKey_XXXX.p8 --key-id XXXX --issuer <issuer-id>
NOTARY_PROFILE=lucid scripts/release.sh 1.0.0   # → dist/Lucid-1.0.0.dmg, dist/appcast.xml
```
