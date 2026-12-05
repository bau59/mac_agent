#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
BUILD="$ROOT/build"
APP="$BUILD/MacAgent.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/MacAgent/Resources/Info.plist")"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$BUILD/dmg"
swiftc -target x86_64-apple-macosx14.0 -sdk "$SDK" -parse-as-library \
  -framework SwiftUI -framework AppKit -framework WebKit -framework CryptoKit -framework Combine -framework Security -framework ServiceManagement -framework UserNotifications \
  "$ROOT/MacAgent/App/MacAgentApp.swift" "$ROOT/MacAgent/App/UpdateManager.swift" "$ROOT/MacAgent/App/Runtime.swift" "$ROOT/MacAgent/App/SessionStore.swift" "$ROOT/MacAgent/App/SafariController.swift" "$ROOT/MacAgent/App/BrowserBridge.swift" "$ROOT/MacAgent/App/WorkflowEngine.swift" "$ROOT/MacAgent/App/AIService.swift" "$ROOT/MacAgent/App/RunHistory.swift" "$ROOT/MacAgent/App/Scheduler.swift" "$ROOT/MacAgent/App/LocalWire.swift" "$ROOT/MacAgent/App/LocalAPI.swift" "$ROOT/MacAgent/App/TunnelManager.swift" "$ROOT/MacAgent/App/AdapterStudio.swift" "$ROOT/MacAgent/App/PromptLibrary.swift" "$ROOT/MacAgent/App/DataStore.swift" "$ROOT/MacAgent/App/Workspaces.swift" "$ROOT/MacAgent/App/Autonomy.swift" -o "$APP/Contents/MacOS/MacAgent"
swiftc -target x86_64-apple-macosx14.0 -sdk "$SDK" "$ROOT/MacAgent/App/SessionStore.swift" "$ROOT/MacAgent/App/LocalWire.swift" "$ROOT/MacAgent/MCP/main.swift" -o "$APP/Contents/MacOS/macagent-mcp"
cp "$ROOT/MacAgent/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/MacAgent/Resources/"{app.html,app.css,app.js,workflow-editor.js,simple-automation.js,workflow-authoring.txt,chatgpt-adapter.js,gemini-adapter.js,deepseek-adapter.js,safari.applescript} "$ROOT/Scripts/install-update.sh" "$APP/Contents/Resources/"
# Render the vector source at all standard macOS icon sizes before signing.
swift "$ROOT/Scripts/render-icon.swift" "$BUILD/MacAgent.iconset"
/usr/bin/iconutil -c icns "$BUILD/MacAgent.iconset" -o "$APP/Contents/Resources/MacAgent.icns"
[[ -s "$APP/Contents/Resources/MacAgent.icns" ]]
zsh "$ROOT/Scripts/bundle-tunnel.sh" "$APP"
# Verify the actual Mach-O deployment target of every shipped executable.
for binary in "$APP/Contents/MacOS/"{MacAgent,macagent-mcp,tunnel-client}; do
  [[ "$(lipo -archs "$binary")" == x86_64 ]]
  minos="$(otool -l "$binary" | awk '
    $1=="cmd" { build=($2=="LC_BUILD_VERSION"); legacy=($2=="LC_VERSION_MIN_MACOSX") }
    build && $1=="minos" {print $2}
    legacy && $1=="version" {print $2}
  ')"
  if ! printf '%s\n' "$minos" | awk -F. 'NF>=2 && $1~/^[0-9]+$/ && $2~/^[0-9]+$/ {n++; if ($1+0>14 || ($1+0==14 && ($2+0>0 || $3+0>0))) bad=1; next} {bad=1} END{exit !(n==1 && !bad)}'; then
    print -u2 "Incompatible deployment target: $binary ($minos); requires macOS 14.0 or earlier"
    exit 1
  fi
  print "Deployment target: ${binary:t} $minos"
done
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
[[ "$(lipo -archs "$APP/Contents/MacOS/MacAgent")" == x86_64 ]]
ditto "$APP" "$BUILD/dmg/MacAgent.app"
ln -s /Applications "$BUILD/dmg/Applications"
# macOS runner can report a transient "Resource busy" after copying a signed bundle.
# Never publish a partial disk image.
dmg="$BUILD/MacAgent-$VERSION.dmg"
for attempt in 1 2 3; do
  if hdiutil create -volname MacAgent -srcfolder "$BUILD/dmg" -ov -format UDZO "$dmg"; then
    hdiutil verify "$dmg"
    break
  fi
  rm -f "$dmg"
  if [[ "$attempt" == 3 ]]; then exit 1; fi
  sleep $((attempt * 3))
done
[[ -s "$dmg" ]]
ditto -c -k --keepParent "$APP" "$BUILD/MacAgent-$VERSION-intel.zip"
print "Created MacAgent $VERSION DMG and ZIP"
