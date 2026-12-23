#!/usr/bin/env bash
# Refuse an app in which any file holds an absolute /Users/ path, or any link points
# to one: a release image should not depend on the machine it was built on.
#
# Usage: ./scripts/check_app_paths.sh <app>
#   e.g. ./scripts/check_app_paths.sh build/export/Brioche.app
#
# Exit 0 when every file and link was read and none holds such a path. Exit 1
# otherwise: those that hold one are named, and a read that failed is said in one line.
# make_dmg.sh asks before it makes an image, notarize_dmg.sh before it uploads.
set -euo pipefail

APP="${1:?usage: check_app_paths.sh <app>}"

[ -d "$APP" ] || { echo "ERROR: app not found: $APP"; exit 1; }

unread() { echo "ERROR: could not read every file of $APP"; exit 1; }

# -O: an app given as a link is searched too; links inside it are not followed.
# Their files are met in their own place, and where they point is read below.
found=0
LC_ALL=C /usr/bin/grep -rOlaF "/Users/" "$APP" || found=$?
# 1 is grep's "no match". Anything above it is a search that did not finish, also
# when it named files first.
[ "$found" -le 1 ] || unread

# The links in the app that point to such a path, whether anything is there or not.
# -H: an app given as a link is entered, and that link is not one of them.
links_to_users() {
  find -H "$APP" -type l -print0 | while IFS= read -r -d '' link; do
    target="$(readlink "$link")" || exit 1
    case "$target" in */Users/*) printf '%s\n' "$link" ;; esac
  done
}
links="$(links_to_users)" || unread
[ -z "$links" ] || printf '%s\n' "$links"

if [ "$found" = 0 ] || [ -n "$links" ]; then
  echo "ERROR: the files above hold an absolute /Users/ path."
  exit 1
fi
