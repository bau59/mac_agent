#!/bin/zsh
set -euo pipefail
APP="$1"
version=v0.0.22
stem="tunnel-client-$version-darwin-amd64"
base="https://github.com/openai/tunnel-client/releases/download/$version"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fetch() {
  local name="$1" digest="$2"
  curl --proto '=https' --tlsv1.2 --fail --location --retry 3 --max-time 180 --output "$tmp/$name" "$base/$name"
  printf '%s  %s\n' "$digest" "$tmp/$name" | shasum -a 256 -c -
}
fetch "$stem.zip" 22a3988cf5f6dd51d122a677fadc95b628256ae176be508919685ca134930b02
fetch "$stem-licenses.txt" 92a63adb0e50399eb5f4604cb7d3139adde545c25b7acd9eca78fef0b7ecf678
fetch "$stem.spdx.json" a3dd5dcd5a87d3ecc4c009b592cad7a9628ec58a2072b03cd4cad94d01d6b1a1
mkdir "$tmp/unpacked"
ditto -x -k "$tmp/$stem.zip" "$tmp/unpacked"
binary="$(find "$tmp/unpacked" -type f -name tunnel-client -print)"
[[ -f "$binary" ]]
[[ "$(lipo -archs "$binary")" == x86_64 ]]
install -m 755 "$binary" "$APP/Contents/MacOS/tunnel-client"
mkdir -p "$APP/Contents/Resources/TunnelLicenses"
cp "$tmp/$stem-licenses.txt" "$tmp/$stem.spdx.json" "$APP/Contents/Resources/TunnelLicenses/"
# Keep upstream license files included in the archive as well.
find "$tmp/unpacked" -type f \( -iname 'LICENSE*' -o -iname 'NOTICE*' \) -exec cp {} "$APP/Contents/Resources/TunnelLicenses/" \;
print "Bundled verified tunnel-client $version (Intel)"
