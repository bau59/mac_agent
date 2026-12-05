#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
APP="$ROOT/build/MacAgent.app"
EXPECTED_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
TESTDIR="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$TESTDIR"' EXIT
/bin/mkdir -p "$TESTDIR/current" "$TESTDIR/new" "$TESTDIR/workspace-good" "$TESTDIR/workspace-bad"
/usr/bin/ditto "$APP" "$TESTDIR/current/MacAgent.app"
/usr/bin/ditto "$APP" "$TESTDIR/new/MacAgent.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 0.0.1" "$TESTDIR/current/MacAgent.app/Contents/Info.plist"
# Model an older installation without a bundled icon.
/usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$TESTDIR/current/MacAgent.app/Contents/Info.plist"
/bin/rm "$TESTDIR/current/MacAgent.app/Contents/Resources/MacAgent.icns"
/usr/bin/codesign --force --deep --sign - "$TESTDIR/current/MacAgent.app"
export MACAGENT_UPDATE_SKIP_LAUNCH=1
/bin/zsh "$ROOT/Scripts/install-update.sh" 99999999 \
  "$TESTDIR/current/MacAgent.app" \
  "$TESTDIR/new/MacAgent.app" \
  "$TESTDIR/workspace-good"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$TESTDIR/current/MacAgent.app/Contents/Info.plist")"
[[ "$VERSION" == "$EXPECTED_VERSION" ]] || { print -u2 "Update failed to replace old version"; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$TESTDIR/current/MacAgent.app/Contents/Info.plist")" == "MacAgent.icns" ]]
/usr/bin/cmp "$APP/Contents/Resources/MacAgent.icns" "$TESTDIR/current/MacAgent.app/Contents/Resources/MacAgent.icns"
/usr/bin/codesign --verify --deep --strict "$TESTDIR/current/MacAgent.app"
# A damaged signed bundle must never overwrite the installed app.
/bin/mkdir -p "$TESTDIR/broken"
/usr/bin/ditto "$APP" "$TESTDIR/broken/MacAgent.app"
print "corrupt" >> "$TESTDIR/broken/MacAgent.app/Contents/Info.plist"
if /bin/zsh "$ROOT/Scripts/install-update.sh" 99999999 \
  "$TESTDIR/current/MacAgent.app" \
  "$TESTDIR/broken/MacAgent.app" \
  "$TESTDIR/workspace-bad"; then
  print -u2 "Invalid signature was accepted!"
  exit 1
fi
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$TESTDIR/current/MacAgent.app/Contents/Info.plist")"
[[ "$VERSION" == "$EXPECTED_VERSION" ]] || { print -u2 "Original app was lost"; exit 1; }
print "Detached updater passed replacement and invalid-signature rollback tests."
