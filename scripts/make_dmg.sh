#!/usr/bin/env bash
# Make the release image from one app.
#
# Usage: ./scripts/make_dmg.sh <app> <dmg>
#   e.g. ./scripts/make_dmg.sh build/export/Brioche.app build/Brioche.dmg
#
# Only the app goes into the image. The folder xcodebuild exports into also
# holds its own by-products (DistributionSummary.plist, ExportOptions.plist,
# Packaging.log), which describe the build and are no part of the product, so
# the image is made from a folder of its own, beside the DMG.
#
# An app in which any file holds an absolute /Users/ path, or any link points
# to one, is refused (check_app_paths.sh).
set -euo pipefail

APP="${1:?usage: make_dmg.sh <app> <dmg>}"
DMG="${2:?usage: make_dmg.sh <app> <dmg>}"

# Before anything can fail: the next steps of a release take the file under this
# name, so an image of another app must not be left there.
rm -f "$DMG"

[ -d "$APP" ] || { echo "ERROR: app not found: $APP"; exit 1; }
"$(dirname "$0")/check_app_paths.sh" "$APP" || { echo "ERROR: the image was not made."; exit 1; }

NAME="$(basename "$APP" .app)"
STAGE="$(dirname "$DMG")/dmg-root"

rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$NAME.app"
hdiutil create \
  -volname "$NAME" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$DMG"
