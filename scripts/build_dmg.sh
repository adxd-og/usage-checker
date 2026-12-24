#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_NAME="UsageTracker"           # internal Xcode project / scheme name
PRODUCT_NAME="Brioche"                # user-facing app name (from project.yml PRODUCT_NAME)
SCHEME="UsageTracker"
CONFIG="Release"
BUILD_DIR="$ROOT/build"
ARCHIVE_PATH="$BUILD_DIR/$PROJECT_NAME.xcarchive"
EXPORT_DIR="$BUILD_DIR/export"
DMG_PATH="$BUILD_DIR/$PRODUCT_NAME.dmg"

cd "$ROOT"

if [ ! -f signing.xcconfig ]; then
  echo "ERROR: signing.xcconfig not found."
  echo "Run ./scripts/setup.sh first."
  exit 1
fi

# Where the archive step makes its packages folder: under /private/tmp, or under
# the folder BRIOCHE_PACKAGES_ROOT names. TMPDIR is not read for it. The path is
# resolved once, by /bin/pwd, which spells it as the volume does (the shell's
# own keeps a case as it was typed), so the place checked here is the place
# mktemp gets. One below /Users/ is refused, through a link too: a release
# image should not depend on the machine it was built on.
CHOSEN_ROOT="${BRIOCHE_PACKAGES_ROOT:-/private/tmp}"
PACKAGES_ROOT="$(CDPATH= cd "$CHOSEN_ROOT" 2>/dev/null && /bin/pwd -P)" \
  || { echo "ERROR: cannot enter the folder BRIOCHE_PACKAGES_ROOT names: $CHOSEN_ROOT"; exit 1; }
case "$PACKAGES_ROOT/" in
  */Users/*)
    echo "ERROR: the packages folder would lie below /Users/: $CHOSEN_ROOT"
    echo "Set BRIOCHE_PACKAGES_ROOT to a folder outside it, such as /private/tmp."
    exit 1
    ;;
esac

# For a Mac whose Xcode is not signed in to the team: an App Store Connect API
# key lets xcodebuild create/fetch the Developer ID provisioning profiles
# (required by the app-group entitlement). With these vars unset the account
# Xcode is signed in to manages the profiles.
AUTH_ARGS=()
if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
  echo "==> Using App Store Connect API key for provisioning"
  AUTH_ARGS=(
    -authenticationKeyPath "$ASC_KEY_PATH"
    -authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
  )
fi

echo "==> Regenerating project"
xcodegen generate

echo "==> Archiving Release build"
# Its own DerivedData, never the one the test suite uses: an archive into the
# shared one left the Release omelette-hook inside the Debug test bundle, and a
# Release helper ignores OMELETTE_AGENT_SOCKET, so the hook end-to-end tests
# then talked to the live app and their fixtures showed up in its Agents panel.
#
# The packages are checked out in a folder made for this build. mktemp makes one
# only this user can open; it goes when this script ends, however it ends.
PACKAGES_DIR="$(mktemp -d "${PACKAGES_ROOT%/}/brioche-packages.XXXXXX")"
trap 'rm -rf "$PACKAGES_DIR"' EXIT
# It starts as a copy of what an earlier build checked out, when there is one, so
# that is not fetched again. -c clones the files where the volume can.
for packages in "$BUILD_DIR/DerivedData-release/SourcePackages" "$BUILD_DIR/DerivedData/SourcePackages"; do
  [ -d "$packages" ] || continue
  cp -Rc "$packages/." "$PACKAGES_DIR"
  break
done
xcodebuild \
  -project "$PROJECT_NAME.xcodeproj" \
  -scheme "$SCHEME" \
  -configuration "$CONFIG" \
  -derivedDataPath "$BUILD_DIR/DerivedData-release" \
  -clonedSourcePackagesDirPath "$PACKAGES_DIR" \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} \
  archive

# Sparkle's signing tool comes with the packages, which go when this script ends.
# update_appcast.sh needs it after that, so it is kept. install puts a new file in
# the place of an earlier one. `find` answers 1 for a folder that is not there.
SIGN_UPDATE="$( { find "$PACKAGES_DIR/artifacts" -type f -name sign_update -not -path "*old_dsa*" 2>/dev/null || true; } | head -1)"
if [ -n "$SIGN_UPDATE" ]; then
  mkdir -p "$BUILD_DIR/release-tools"
  install -m 755 "$SIGN_UPDATE" "$BUILD_DIR/release-tools/sign_update"
else
  echo "==> No signing tool to keep: the packages hold no sign_update"
fi

echo "==> Generating exportOptions.plist (Team ID from signing.xcconfig — kept out of git)"
TEAM_ID="$(sed -n 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*//p' signing.xcconfig | tr -d '[:space:]')"
if [ -z "$TEAM_ID" ]; then
  echo "ERROR: DEVELOPMENT_TEAM not found in signing.xcconfig"
  exit 1
fi
cat > "$ROOT/scripts/exportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>destination</key>
    <string>export</string>
    <key>teamID</key>
    <string>$TEAM_ID</string>
    <key>signingStyle</key>
    <string>automatic</string>
</dict>
</plist>
PLIST

echo "==> Exporting archive with Developer ID re-sign"
rm -rf "$EXPORT_DIR"
xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$ROOT/scripts/exportOptions.plist" \
  -allowProvisioningUpdates \
  ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"}

echo "==> Verifying signatures"
APP="$EXPORT_DIR/$PRODUCT_NAME.app"
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | tail -5

echo "==> Building DMG"
# The image holds the app alone; make_dmg.sh says why. It is not notarized yet:
# notarize_dmg.sh does that, and by its default route replaces this image with
# one made from the notarized app.
"$ROOT/scripts/make_dmg.sh" "$APP" "$DMG_PATH"

echo "==> Done"
echo "App:  $APP"
echo "DMG:  $DMG_PATH"
du -h "$DMG_PATH"
