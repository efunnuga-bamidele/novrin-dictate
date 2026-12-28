#!/bin/bash
# Builds dist/: the app and a disk image. The family's script does the work; this one makes the copyright line say "Novrin".
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck disable=SC1091
source ./app.env
../../novrin-kit/scripts/package-app.sh "$PWD" --app-only >/dev/null
app="dist/$NAME.app"
/usr/libexec/PlistBuddy -c "Set :NSHumanReadableCopyright Copyright © 2026 Novrin. MIT licence." "$app/Contents/Info.plist"
# Debug notes hold the folder this was built in, and with it the user's name
strip -S "$app/Contents/MacOS/$EXECUTABLE"
codesign --force --sign - --options runtime --entitlements app.entitlements "$app"
codesign --verify --strict "$app"
if grep -rqaF "/Users/" "$app"; then echo "A path of this Mac is still in the app" >&2; exit 1; fi
work=$(mktemp -d "${TMPDIR:-/tmp}/novrin-package.XXXXXX")
trap 'rm -r "$work"' EXIT
ditto "$app" "$work/$NAME.app"
ln -s /Applications "$work/Applications"
hdiutil create -quiet -ov -volname "$NAME" -srcfolder "$work" -format UDZO "dist/$SLUG-$(cat VERSION)-$(uname -m).dmg"
ls -d "$PWD"/dist/*
