#!/bin/zsh

set -euo pipefail

root="${0:A:h:h}"
cd "$root"

identity="${EIRLO_DEVELOPER_ID:-}"
notary_profile="${EIRLO_NOTARY_PROFILE:-}"
team="${EIRLO_DEVELOPMENT_TEAM:-}"
export EIRLO_SPARKLE_ACCOUNT="${EIRLO_SPARKLE_ACCOUNT:-io.pelagia.eirlo}"
if [[ -z "$identity" || -z "$notary_profile" || -z "$team" ]]; then
  echo "Set EIRLO_DEVELOPER_ID, EIRLO_DEVELOPMENT_TEAM, and EIRLO_NOTARY_PROFILE for the release signer." >&2
  exit 64
fi
if ! printf '%s\n' "$team" | grep -Eq '^[A-Z0-9]{10}$'; then
  echo "EIRLO_DEVELOPMENT_TEAM must be a ten-character Apple Team ID." >&2
  exit 64
fi
if ! security find-identity -v -p codesigning | awk -v identity="$identity" -v team="$team" '
  index($0, "Developer ID Application:") && index($0, "(" team ")") && index($0, identity) { found=1 }
  END { exit !found }
'; then
  echo "The selected Developer ID Application identity for team $team is missing from the Keychain." >&2
  exit 69
fi

if [[ "$(git branch --show-current)" != main ]]; then
  echo "Stage releases from main only." >&2
  exit 65
fi
source_commit="$(git rev-parse HEAD)"
candidate="$(python3 Scripts/release_policy.py)"
if [[ "$(git rev-parse "refs/tags/$candidate^{commit}")" != "$source_commit" ]]; then
  echo "The signed build must match the release tag." >&2
  exit 65
fi
if [[ -n "$(git status --porcelain)" ]]; then
  echo "Build a public release from a clean, committed checkout." >&2
  exit 65
fi

derived_data="$root/.derived-distribution"
xcodegen generate
xcodebuild -project Eirlo.xcodeproj -scheme Eirlo -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$derived_data" \
  -disableAutomaticPackageResolution ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  EIRLO_UPDATES_ENABLED=YES CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" build
if [[ "$(git rev-parse HEAD)" != "$source_commit" || -n "$(git status --porcelain)" ]]; then
  echo "The source checkout changed during the build." >&2
  exit 65
fi

product="$derived_data/Build/Products/Release/Eirlo.app"
info="$product/Contents/Info.plist"
[[ "$(plutil -extract EirloUpdatesEnabled raw "$info")" == YES ]]
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$info")"
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$info")"
minimum_os="$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$info")"
if ! printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' ||
   ! printf '%s\n' "$build" | grep -Eq '^[1-9][0-9]*$' || [[ "$minimum_os" != 26.0 ]]; then
  echo "Expected a stable semantic version, a positive build number, and the cask minimum of macOS 26.0." >&2
  exit 65
fi

output="$root/release-archives/v$version"
if [[ -e "$output" ]]; then
  echo "Release output already exists: $output" >&2
  exit 73
fi
mkdir -p "${output:h}"
stage="$(mktemp -d "${output:h}/.eirlo.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

export SPARKLE_BIN_DIR="$derived_data/SourcePackages/artifacts/sparkle/Sparkle/bin"
sparkle_key="$("$SPARKLE_BIN_DIR/generate_keys" --account "$EIRLO_SPARKLE_ACCOUNT" -p)"
if [[ -z "$sparkle_key" || "$sparkle_key" != "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$info")" ]]; then
  echo "The Sparkle Keychain key must match SUPublicEDKey in the app." >&2
  exit 65
fi

app="$stage/Eirlo.app"
ditto "$product" "$app"
codesign --verify --deep --strict --verbose=2 \
  -R="anchor apple generic and identifier \"io.pelagia.eirlo\" and certificate leaf[subject.OU] = \"$team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" \
  "$app"
helper="$app/Contents/MacOS/EirloFanHelper"
watchdog="$app/Contents/MacOS/EirloWatchdog"
daemon_signer="anchor apple generic and certificate leaf[subject.OU] = \"$team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
codesign --verify --strict -R="identifier \"io.pelagia.eirlo.smcfanhelper\" and $daemon_signer" "$helper"
codesign --verify --strict -R="identifier \"io.pelagia.eirlo.watchdog\" and $daemon_signer" "$watchdog"
[[ "$(lipo -archs "$app/Contents/MacOS/Eirlo")" == arm64 ]]
[[ "$(lipo -archs "$helper")" == arm64 ]]
[[ "$(lipo -archs "$watchdog")" == arm64 ]]
[[ -f "$app/Contents/Resources/LICENSE" ]]
[[ -f "$app/Contents/Resources/ThirdPartyNotices.txt" ]]

ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/notarization.zip"
if ! xcrun notarytool submit "$stage/notarization.zip" --keychain-profile "$notary_profile" --wait --output-format json > "$stage/notary-result.json" ||
   [[ "$(plutil -extract status raw "$stage/notary-result.json")" != Accepted ]]; then
  cat "$stage/notary-result.json" >&2
  exit 65
fi
xcrun stapler staple "$app"
xcrun stapler validate "$app"
syspolicy_check distribution "$app"

mkdir "$stage/release"
archive="Eirlo-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/release/$archive"
(
  cd "$stage/release"
  shasum -a 256 "$archive" > "$archive.sha256"
)
sha="$(awk '{print $1}' "$stage/release/$archive.sha256")"
download_prefix="https://github.com/MandalorianY/Eirlo/releases/download/v$version"
"$root/Scripts/generate-appcast.sh" "$stage/release" "$download_prefix"
"$SPARKLE_BIN_DIR/sign_update" --account "$EIRLO_SPARKLE_ACCOUNT" --verify "$stage/release/appcast.xml"
xmllint --noout "$stage/release/appcast.xml"
enclosure='/rss/channel/item/enclosure'
[[ "$(xmllint --xpath "string($enclosure/@url)" "$stage/release/appcast.xml")" == "$download_prefix/$archive" ]]
signature="$(xmllint --xpath "string($enclosure/@*[local-name()='edSignature'])" "$stage/release/appcast.xml")"
"$SPARKLE_BIN_DIR/sign_update" --account "$EIRLO_SPARKLE_ACCOUNT" --verify "$stage/release/$archive" "$signature"
xcrun swift Scripts/verify-update.swift "$stage/release/appcast.xml" "$stage/release/$archive" "$download_prefix/$archive"

"$root/Scripts/archive-source.sh" "$version" "$source_commit" "$derived_data/SourcePackages" "$stage/release"

EIRLO_SPM_DIR="$derived_data/SourcePackages" python3 Scripts/check-packages.py "$version" "$stage/release/Eirlo-$version.cdx.json"
(
  cd "$stage/release"
  for file in "Eirlo-$version-source.tar.gz" "Eirlo-$version.cdx.json"; do
    shasum -a 256 "$file" > "$file.sha256"
  done
)

cat > "$stage/release/eirlo.rb" <<CASK
cask "eirlo" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/MandalorianY/Eirlo/releases/download/v#{version}/Eirlo-#{version}.zip"
  name "Eirlo"
  desc "Menu bar temperature monitor and fan controller for Apple silicon Macs"
  homepage "https://github.com/MandalorianY/Eirlo"

  livecheck do
    url "https://mandaloriany.github.io/Eirlo/appcast.xml"
    strategy :sparkle
  end

  auto_updates true
  depends_on arch: :arm64, macos: :tahoe

  app "Eirlo.app"

  uninstall quit: "io.pelagia.eirlo",
            script: {
              executable: "/bin/sh",
              args:       ["-c", <<~'SH'.chomp],
                if /usr/bin/pgrep -q -x Eirlo; then
                  echo "Eirlo is still running. Quit it before removing or replacing it." >&2
                  exit 1
                fi
                journal=/private/var/db/io.pelagia.eirlo.smcfanhelper.fans.plist
                if [ -e "\$journal" ] || [ -L "\$journal" ]; then
                  if [ ! -f "\$journal" ] || [ -L "\$journal" ] ||
                     [ "\$(/usr/bin/plutil -convert json -o - "\$journal" 2>/dev/null)" != '[]' ]; then
                    echo "System fan control is unconfirmed. Keep Eirlo installed until recovery succeeds." >&2
                    exit 1
                  fi
                fi
              SH
            }

  zap trash: "~/Library/Preferences/io.pelagia.eirlo.plist"
end
CASK
ruby -c "$stage/release/eirlo.rb"
python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$stage/release" "$output"
echo "Verified release artifacts are in $output"
