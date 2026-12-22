#!/usr/bin/env bash
# Refuse an app in which any file holds an absolute /Users/ path: a release image
# should not depend on the machine it was built on.
#
# Usage: ./scripts/check_app_paths.sh <app>
#   e.g. ./scripts/check_app_paths.sh build/export/Brioche.app
#
# Exit 0 when every file was read and none holds such a path. Exit 1 otherwise,
# after the names of the files that hold one or could not be read. make_dmg.sh
# asks before it makes an image, notarize_dmg.sh before it uploads.
set -euo pipefail

APP="${1:?usage: check_app_paths.sh <app>}"

[ -d "$APP" ] || { echo "ERROR: app not found: $APP"; exit 1; }

# -O: an app given as a link is searched too; links inside it are not followed,
# their files are met in their own place.
found=0
LC_ALL=C /usr/bin/grep -rOlaF "/Users/" "$APP" || found=$?
# 1 is grep's "no match". Anything above it is a search that did not finish, also
# when it named files first.
case "$found" in
  0) echo "ERROR: the files above hold an absolute /Users/ path."; exit 1 ;;
  1) ;;
  *) echo "ERROR: could not read every file of $APP"; exit 1 ;;
esac
