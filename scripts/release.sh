#!/bin/bash
# Headless TestFlight release: generate -> archive -> export -> upload.
# The team, App Store Connect key and signing keychain come from
# ~/.config/nosh/release.env (see scripts/release.env.example). Nothing that
# identifies them is stored in this repo.
#
# Usage:
#   scripts/release.sh
#   scripts/release.sh --skip-upload
#   scripts/release.sh --build-number 2393.18.05 --skip-xcodegen
set -euo pipefail

SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPTS_DIR/.." && pwd)"
cd "$PROJECT_DIR"

BUILD_NUMBER=""
SKIP_XCODEGEN=0
SKIP_UPLOAD=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build-number)
      [[ $# -ge 2 ]] || { echo "--build-number requires a value" >&2; exit 2; }
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --skip-xcodegen)
      SKIP_XCODEGEN=1
      shift
      ;;
    --skip-upload)
      SKIP_UPLOAD=1
      shift
      ;;
    *)
      echo "Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

SETTINGS="${NOSH_RELEASE_SETTINGS:-$HOME/.config/nosh/release.env}"
if [[ ! -f "$SETTINGS" ]]; then
  echo "Missing release settings: $SETTINGS" >&2
  echo "Copy scripts/release.env.example there and fill it in." >&2
  exit 1
fi
source "$SETTINGS"
for name in NOSH_TEAM_ID NOSH_ASC_KEY_ID NOSH_ASC_ISSUER_ID NOSH_ASC_KEY_FILE NOSH_KEYCHAIN NOSH_KEYCHAIN_PASSWORD_FILE; do
  [[ -n "${!name:-}" ]] || { echo "Set $name in $SETTINGS (see scripts/release.env.example)" >&2; exit 1; }
done
for name in NOSH_ASC_KEY_FILE NOSH_KEYCHAIN NOSH_KEYCHAIN_PASSWORD_FILE; do
  [[ -f "${!name}" ]] || { echo "$name in $SETTINGS names a file that isn't there: ${!name}" >&2; exit 1; }
done

if [[ -z "$BUILD_NUMBER" ]]; then
  BUILD_NUMBER="$(python3 - <<'PY'
from datetime import datetime, timezone

now = datetime.now(timezone.utc)
epoch = datetime(2020, 1, 1, tzinfo=timezone.utc)
days_since_epoch = (now.date() - epoch.date()).days + 1
print(f"{days_since_epoch}.{now.hour}.{now.minute:02d}")
PY
)"
fi

ARCHIVE=/tmp/Nosh-release.xcarchive
EXPORT=/tmp/Nosh-release-export
ARCHIVE_LOG=/tmp/nosh-release-archive.log
EXPORT_LOG=/tmp/nosh-release-export.log
EXPORT_OPTIONS=/tmp/nosh-export-options.plist

echo "Preparing Nosh TestFlight build $BUILD_NUMBER..."
rm -rf "$ARCHIVE" "$EXPORT"
if [[ "$SKIP_XCODEGEN" -eq 0 ]]; then
  xcodegen generate
fi

# Release archives must be signed at archive time so target entitlements are
# embedded before export. The dedicated distribution keychain and explicit
# Release provisioning profiles make this work in a headless session.
security unlock-keychain -p "$(<"$NOSH_KEYCHAIN_PASSWORD_FILE")" "$NOSH_KEYCHAIN"
# Unlocking the keychain is not enough for a noninteractive archive when the
# private key's access control list has not authorized Apple's signing tools.
# Keep that authorization on the dedicated build keychain so codesign does not
# display a password prompt during local or headless releases.
security set-key-partition-list \
  -S apple-tool:,apple:,codesign: \
  -s \
  -k "$(<"$NOSH_KEYCHAIN_PASSWORD_FILE")" \
  "$NOSH_KEYCHAIN" >/dev/null
xcodebuild archive \
  -project Nosh.xcodeproj \
  -scheme Nosh \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  DEVELOPMENT_TEAM="$NOSH_TEAM_ID" \
  OTHER_CODE_SIGN_FLAGS="--keychain $NOSH_KEYCHAIN" \
  | tee "$ARCHIVE_LOG" | grep -E "ARCHIVE (SUCCEEDED|FAILED)"
grep -q "ARCHIVE SUCCEEDED" "$ARCHIVE_LOG"

cp "$SCRIPTS_DIR/export-options.plist" "$EXPORT_OPTIONS"
plutil -insert teamID -string "$NOSH_TEAM_ID" "$EXPORT_OPTIONS"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  -allowProvisioningUpdates \
  -authenticationKeyPath "$NOSH_ASC_KEY_FILE" \
  -authenticationKeyID "$NOSH_ASC_KEY_ID" \
  -authenticationKeyIssuerID "$NOSH_ASC_ISSUER_ID" \
  OTHER_CODE_SIGN_FLAGS="--keychain $NOSH_KEYCHAIN" \
  | tee "$EXPORT_LOG" | grep -E "EXPORT (SUCCEEDED|FAILED)"
grep -q "EXPORT SUCCEEDED" "$EXPORT_LOG"

IPA="$(find "$EXPORT" -maxdepth 1 -name '*.ipa' -print -quit)"
[[ -n "$IPA" ]] || { echo "Export succeeded but no IPA was produced" >&2; exit 1; }
echo "Exported $IPA"

if [[ "$SKIP_UPLOAD" -eq 1 ]]; then
  echo "Upload skipped."
  exit 0
fi

xcrun altool --upload-app -f "$IPA" -t ios \
  --apiKey "$NOSH_ASC_KEY_ID" --apiIssuer "$NOSH_ASC_ISSUER_ID" --p8-file-path "$NOSH_ASC_KEY_FILE"
