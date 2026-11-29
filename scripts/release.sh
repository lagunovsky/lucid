#!/bin/bash
# Builds a universal, signed and notarized Lucid.app and packs it into dist/Lucid-<version>.zip.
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

./build.sh --clean --dist --version="$VERSION" --build-number="$(git rev-list --count HEAD)"
APP="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Lucid.app"

DIST_DIR="$ROOT_DIR/dist"
rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

echo "Submitting for notarization..."
SUBMISSION="$DIST_DIR/notarize.zip"
ditto -c -k --keepParent "$APP" "$SUBMISSION"
RESULT="$(xcrun notarytool submit "$SUBMISSION" "${NOTARY_AUTH[@]}" --wait --output-format json)"
rm "$SUBMISSION"

STATUS="$(plutil -extract status raw -o - - <<<"$RESULT")"
if [[ "$STATUS" != "Accepted" ]]; then
    echo "Notarization failed: $STATUS" >&2
    SUBMISSION_ID="$(plutil -extract id raw -o - - <<<"$RESULT")"
    xcrun notarytool log "$SUBMISSION_ID" "${NOTARY_AUTH[@]}" >&2 || true
    exit 1
fi

echo "Stapling..."
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"

ARCHIVE="$DIST_DIR/Lucid-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ARCHIVE"
echo "Release archive: $ARCHIVE"
