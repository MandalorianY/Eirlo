#!/bin/bash
set -euo pipefail

app=$1
output=$2
info="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$info")
build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$info")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[1-9][0-9]*$ ]]

stage=$(mktemp -d "$output/preview.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/payload"
ditto "$app" "$stage/payload/Eirlo.app"
install -m 755 Scripts/install-local-helper.sh "$stage/payload/Install Eirlo.command"

archive=Eirlo-preview-arm64.zip
ditto -c -k --sequesterRsrc "$stage/payload" "$stage/$archive"
unzip -tq "$stage/$archive"

# Verify the delivered files, not just the input bundle. Never run the installer in CI.
ditto -x -k "$stage/$archive" "$stage/unpacked"
installer="$stage/unpacked/Install Eirlo.command"
contents="$stage/unpacked/Eirlo.app/Contents"
test -x "$installer"
cmp Scripts/install-local-helper.sh "$installer"
codesign --verify --deep --strict "$stage/unpacked/Eirlo.app"
dashboard="$contents/Helpers/EirloDashboard.app/Contents/MacOS/EirloDashboard"
test -x "$dashboard"
test "$(lipo -archs "$dashboard")" = arm64
test -x "$contents/MacOS/EirloFanHelper"
test -x "$contents/MacOS/EirloWatchdog"

test "$(plutil -extract EirloUpdatesEnabled raw "$contents/Info.plist")" = NO
for locale in en fr zh-Hans; do
  for bundle in "$contents" "$contents/Helpers/EirloDashboard.app/Contents"; do
    plutil -lint "$bundle/Resources/$locale.lproj/Localizable.strings"
  done
done

# An internal verification artifact, not a second release channel.
(cd "$stage" && shasum -a 256 "$archive" > "$archive.sha256")
mv -f "$stage/$archive" "$stage/$archive.sha256" "$output"
echo "Local test ZIP and checksum: $output ($version build $build)"
