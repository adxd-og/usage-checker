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
set -euo pipefail

APP="${1:?usage: make_dmg.sh <app> <dmg>}"
DMG="${2:?usage: make_dmg.sh <app> <dmg>}"

[ -d "$APP" ] || { echo "ERROR: app not found: $APP"; exit 1; }

NAME="$(basename "$APP" .app)"
STAGE="$(dirname "$DMG")/dmg-root"

rm -rf "$STAGE"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$NAME.app"
rm -f "$DMG"
hdiutil create \
  -volname "$NAME" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$DMG"
