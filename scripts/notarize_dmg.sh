#!/usr/bin/env bash
#
# Notarize the release ./scripts/build_dmg.sh built and leave build/Brioche.dmg
# ready to publish.
#
# Two routes:
#
#   Default: the account Xcode is signed in to (Xcode → Settings → Accounts),
#   the same one that signs the export. The archive is uploaded to Apple's
#   notary service, the notarized app comes back with its ticket stapled, and
#   the DMG is made again around that app. The ticket is on the app; the image
#   itself carries none. Nothing is stored in the keychain for it.
#
#       ./scripts/notarize_dmg.sh
#
#   NOTARY_PROFILE=<name>: a notarytool keychain profile. The DMG itself is
#   submitted and stapled. One-time setup: an app-specific password from
#   https://appleid.apple.com/account/manage, then
#
#       xcrun notarytool store-credentials "<name>" \
#          --apple-id "you@example.com" \
#          --team-id "XXXXXXXXXX" \
#          --password "abcd-efgh-ijkl-mnop"
#
#       NOTARY_PROFILE="<name>" ./scripts/notarize_dmg.sh
#
# Other settings, all optional: DMG_PATH (where the image is, default
# build/Brioche.dmg), NOTARY_TIMEOUT (seconds to wait for Apple's verdict on
# the default route, default 3600), NOTARY_POLL (seconds between asks, 30).
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
PRODUCT_NAME="Brioche"
DMG_PATH="${DMG_PATH:-$BUILD_DIR/$PRODUCT_NAME.dmg}"
ARCHIVE_PATH="$BUILD_DIR/UsageTracker.xcarchive"
EXPORTED_APP="$BUILD_DIR/export/$PRODUCT_NAME.app"
NOTARIZED_DIR="$BUILD_DIR/notarized"
EXPORT_OPTIONS="$ROOT/scripts/exportOptions.plist"
KEYCHAIN_PROFILE="${NOTARY_PROFILE:-}"
TIMEOUT="${NOTARY_TIMEOUT:-3600}"
POLL="${NOTARY_POLL:-30}"

STEP="startup"
log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
trap 'log "FAILED during: $STEP (exit $?)"' ERR

phase_started=$SECONDS
phase() {
  STEP="$1"
  phase_started=$SECONDS
  log "==> $1"
}
phase_done() { log "    done in $((SECONDS - phase_started))s"; }

# What goes to Apple is the archive on one route and the image of the exported
# app on the other; make_dmg.sh would refuse the app only after the upload. An app
# that is not there is left to the route that needs it.
phase "checking the app for absolute /Users/ paths"
for app in "$ARCHIVE_PATH/Products/Applications/$PRODUCT_NAME.app" "$EXPORTED_APP"; do
  [ -d "$app" ] || continue
  "$ROOT/scripts/check_app_paths.sh" "$app" || { log "    nothing was uploaded"; exit 1; }
done
phase_done

phase "network preflight (Apple reachability)"
curl -sS --max-time 10 -o /dev/null https://appstoreconnect.apple.com \
  || { log "    Apple is unreachable — check the connection and retry"; exit 1; }
phase_done

# ---------------------------------------------------------------------------
# Route 2: a notarytool keychain profile; the DMG itself is submitted.
# ---------------------------------------------------------------------------
if [ -n "$KEYCHAIN_PROFILE" ]; then
  if [ ! -f "$DMG_PATH" ]; then
    log "DMG not found at $DMG_PATH — run ./scripts/build_dmg.sh first"
    exit 1
  fi
  log "DMG: $DMG_PATH ($(du -h "$DMG_PATH" | cut -f1 | tr -d ' ')), profile: $KEYCHAIN_PROFILE"

  # A corrupted DMG makes notarytool hang silently at upload (it fails an internal
  # "disk image potentiality test" visible only with --verbose) — catch it here.
  phase "DMG integrity check"
  hdiutil verify "$DMG_PATH" > /dev/null 2>&1 \
    || { log "    DMG is corrupted (hdiutil verify failed) — rebuild with ./scripts/build_dmg.sh"; exit 1; }
  phase_done

  # Upload and verdict are separate phases so a stall is attributable: if the last
  # line you see is the upload phase, it's the network; if it's the wait phase,
  # it's Apple's queue.
  phase "upload to Apple notary service"
  SUBMIT_OUT=$(xcrun notarytool submit "$DMG_PATH" --keychain-profile "$KEYCHAIN_PROFILE" 2>&1) \
    || { printf '%s\n' "$SUBMIT_OUT"; exit 1; }
  SUBMISSION_ID=$(printf '%s\n' "$SUBMIT_OUT" | awk '/^ *id: /{print $2; exit}')
  [ -n "$SUBMISSION_ID" ] || { log "    could not parse submission id from:"; printf '%s\n' "$SUBMIT_OUT"; exit 1; }
  log "    uploaded, submission id: $SUBMISSION_ID"
  phase_done

  phase "waiting for Apple's verdict (id $SUBMISSION_ID)"
  xcrun notarytool wait "$SUBMISSION_ID" --keychain-profile "$KEYCHAIN_PROFILE" \
    || { log "    verdict not Accepted — fetching the notary log:"; \
         xcrun notarytool log "$SUBMISSION_ID" --keychain-profile "$KEYCHAIN_PROFILE" || true; exit 1; }
  phase_done

  phase "stapling ticket onto DMG"
  xcrun stapler staple "$DMG_PATH"
  phase_done

  phase "validating staple"
  xcrun stapler validate "$DMG_PATH"
  # The DMG container itself is unsigned, so spctl prints "rejected / no usable
  # signature" here — expected and harmless; the .app inside carries the ticket.
  spctl -a -t open --context context:primary-signature -vv "$DMG_PATH" || true
  phase_done

  log "==> Done. $DMG_PATH is notarized and ready to publish."
  exit 0
fi

# ---------------------------------------------------------------------------
# Route 1 (default): the Xcode account; the archive is uploaded.
# ---------------------------------------------------------------------------
[ -d "$ARCHIVE_PATH" ] || { log "archive not found at $ARCHIVE_PATH — run ./scripts/build_dmg.sh first"; exit 1; }
[ -d "$EXPORTED_APP" ] || { log "exported app not found at $EXPORTED_APP — run ./scripts/build_dmg.sh first"; exit 1; }
[ -f "$EXPORT_OPTIONS" ] || { log "$EXPORT_OPTIONS not found — run ./scripts/build_dmg.sh first"; exit 1; }
log "archive: $ARCHIVE_PATH, through the Xcode account"

# Asks Apple for the notarized app of this archive. Sets EXPORT_STATE to
# "ready" (the app is in $NOTARIZED_DIR), "processing" (uploaded, no verdict
# yet) or "other" (not uploaded, refused, or the ask itself failed), with
# xcodebuild's words in EXPORT_OUT.
ask_for_notarized_app() {
  rm -rf "$NOTARIZED_DIR"
  if EXPORT_OUT=$(xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE_PATH" -exportPath "$NOTARIZED_DIR" 2>&1); then
    EXPORT_STATE="ready"
  elif printf '%s' "$EXPORT_OUT" | grep -q "is processing"; then
    EXPORT_STATE="processing"
  else
    EXPORT_STATE="other"
  fi
}

# An archive uploaded by an earlier run is not uploaded twice.
phase "asking whether this archive is already notarized"
ask_for_notarized_app
log "    $EXPORT_STATE"
phase_done

if [ "$EXPORT_STATE" = "other" ]; then
  phase "upload to Apple notary service"
  UPLOAD_OPTIONS="$BUILD_DIR/exportOptions-upload.plist"
  UPLOAD_LOG="$BUILD_DIR/notarize-upload.log"
  cp "$EXPORT_OPTIONS" "$UPLOAD_OPTIONS"
  /usr/libexec/PlistBuddy -c "Set :destination upload" "$UPLOAD_OPTIONS"
  rm -rf "$BUILD_DIR/notary-upload"
  xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$BUILD_DIR/notary-upload" \
    -exportOptionsPlist "$UPLOAD_OPTIONS" \
    -allowProvisioningUpdates > "$UPLOAD_LOG" 2>&1 \
    || { log "    upload failed — the end of $UPLOAD_LOG:"; grep -v "Progress " "$UPLOAD_LOG" | tail -20; exit 1; }
  phase_done
  EXPORT_STATE="processing"
fi

phase "waiting for Apple's verdict"
waited=0
while [ "$EXPORT_STATE" = "processing" ]; do
  if [ "$waited" -ge "$TIMEOUT" ]; then
    log "    no verdict after ${TIMEOUT}s — run this script again later; the archive is not uploaded twice"
    exit 1
  fi
  sleep "$POLL"
  waited=$((waited + POLL))
  ask_for_notarized_app
done
if [ "$EXPORT_STATE" != "ready" ]; then
  log "    not notarized — xcodebuild said:"
  printf '%s\n' "$EXPORT_OUT" | tail -20
  exit 1
fi
phase_done

NOTARIZED_APP="$NOTARIZED_DIR/$PRODUCT_NAME.app"

# The notarized app must be the build that was exported and checked, not an
# older upload of an archive at the same path.
phase "comparing the notarized app with the exported one"
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
WANT="$(cdhash "$EXPORTED_APP")"
GOT="$(cdhash "$NOTARIZED_APP")"
if [ -z "$WANT" ] || [ "$WANT" != "$GOT" ]; then
  log "    the notarized app is another build (exported ${WANT:-none}, notarized ${GOT:-none}) — run ./scripts/build_dmg.sh again"
  exit 1
fi
phase_done

phase "validating the app's ticket"
xcrun stapler validate "$NOTARIZED_APP"
spctl -a -t exec -vv "$NOTARIZED_APP"
phase_done

phase "making the DMG from the notarized app"
"$ROOT/scripts/make_dmg.sh" "$NOTARIZED_APP" "$DMG_PATH"
hdiutil verify "$DMG_PATH" > /dev/null 2>&1 \
  || { log "    the new DMG is corrupted (hdiutil verify failed)"; exit 1; }
phase_done

log "==> Done. $DMG_PATH holds the notarized app and is ready to publish."
