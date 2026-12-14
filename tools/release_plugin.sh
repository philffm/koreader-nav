#!/bin/sh
# Builds the Kindle plugin zip and its checksum file for a GitHub release.
# Upload both next to the APK: the plugin's "Update" menu only accepts a release that has them.
# Usage: tools/release_plugin.sh [output folder]
set -e
cd "$(dirname "$0")/.."
version=$(sed -n 's/^return "\(.*\)"$/\1/p' koreader/ridedisplay.koplugin/rideversion.lua)
[ -n "$version" ] || { echo "no version in rideversion.lua" >&2; exit 1; }
out=${1:-build/release}
mkdir -p "$out"
out=$(cd "$out" && pwd)
zip="$out/ridedisplay.koplugin-$version.zip"
rm -f "$zip" "$zip.sha256"
(cd koreader && COPYFILE_DISABLE=1 zip -qr "$zip" ridedisplay.koplugin -x '*.DS_Store')
(cd "$out" && shasum -a 256 "$(basename "$zip")" > "$(basename "$zip").sha256")
echo "$zip"; cat "$zip.sha256"
