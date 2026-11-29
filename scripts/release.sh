#!/bin/bash
# Builds a universal, signed and notarized Lucid.app and packs it into dist/Lucid-<version>.dmg.
#
# Usage: scripts/release.sh <version>
#
# Notarization credentials, one of:
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID   App Store Connect API key (used in CI)
#   NOTARY_PROFILE                                     profile saved with `xcrun notarytool store-credentials`
set -euo pipefail

VERSION="${1:?Usage: $0 <version>}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    NOTARY_AUTH=(--keychain-profile "$NOTARY_PROFILE")
elif [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
    NOTARY_AUTH=(--key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" --issuer "${NOTARY_ISSUER_ID:?}")
else
    echo "Error: set NOTARY_PROFILE, or NOTARY_KEY_PATH + NOTARY_KEY_ID + NOTARY_ISSUER_ID" >&2
    exit 1
fi

SIGN_ID="$(security find-identity -v -p codesigning | grep "Developer ID Application" | head -1 | sed 's/.*"\(.*\)".*/\1/')"
if [[ -z "$SIGN_ID" ]]; then
    echo "Error: no Developer ID Application identity in the keychain" >&2
    exit 1
fi

notarize() {
    local file="$1" result status
    echo "Notarizing $(basename "$file")..."
    result="$(xcrun notarytool submit "$file" "${NOTARY_AUTH[@]}" --wait --output-format json)"
    status="$(plutil -extract status raw -o - - <<<"$result")"
    if [[ "$status" != "Accepted" ]]; then
        echo "Notarization failed: $status" >&2
        xcrun notarytool log "$(plutil -extract id raw -o - - <<<"$result")" "${NOTARY_AUTH[@]}" >&2 || true
        exit 1
    fi
}

./build.sh --clean --dist --sign-id="$SIGN_ID" --version="$VERSION" --build-number="$(git rev-list --count HEAD)"
APP="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Lucid.app"

DIST_DIR="$ROOT_DIR/dist"
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

# The app gets its own ticket, so it opens offline once copied out of the disk image
ditto -c -k --keepParent "$APP" "$DIST_DIR/Lucid.zip"
notarize "$DIST_DIR/Lucid.zip"
rm "$DIST_DIR/Lucid.zip"
xcrun stapler staple "$APP"

echo "Creating disk image..."
STAGING="$DIST_DIR/dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/Lucid.app"
ln -s /Applications "$STAGING/Applications"
DMG="$DIST_DIR/Lucid-$VERSION.dmg"
hdiutil create -volname "Lucid" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGING"

codesign --force --sign "$SIGN_ID" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

spctl --assess --type open --context context:primary-signature --verbose "$DMG"
echo "Release image: $DMG"
