#!/bin/zsh

set -euo pipefail

root="${0:A:h:h}"
cd "$root"

export EIRLO_SPARKLE_ACCOUNT="${EIRLO_SPARKLE_ACCOUNT:-io.pelagia.eirlo}"
community=0
case "${1:-}" in
  --community) community=1 ;;
  "") ;;
  *) exit 64 ;;
esac
if (( ! community )); then
  identity="${EIRLO_DEVELOPER_ID:-}"
  notary_profile="${EIRLO_NOTARY_PROFILE:-}"
  team="${EIRLO_DEVELOPMENT_TEAM:-}"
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
signing=(CODE_SIGN_IDENTITY=- EIRLO_APP_HARDENED_RUNTIME=NO)
if (( community )); then
  grep -Fxq "${candidate#v}" Scripts/community-versions.txt || exit 65
else
  if grep -Fxq "${candidate#v}" Scripts/community-versions.txt; then
    echo "This version is reserved for the community signer." >&2
    exit 65
  fi
  signing=(CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team")
fi
packages="${EIRLO_SPM_DIR:-$derived_data/SourcePackages}"
xcodegen generate
xcodebuild -project Eirlo.xcodeproj -scheme Eirlo -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$derived_data" \
  -disableAutomaticPackageResolution -clonedSourcePackagesDirPath "$packages" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  EIRLO_UPDATES_ENABLED=YES CODE_SIGN_STYLE=Manual "${signing[@]}" build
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

export SPARKLE_BIN_DIR="$packages/artifacts/sparkle/Sparkle/bin"
sparkle_key="$("$SPARKLE_BIN_DIR/generate_keys" --account "$EIRLO_SPARKLE_ACCOUNT" -p)"
if [[ -z "$sparkle_key" || "$sparkle_key" != "$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' "$info")" ]]; then
  echo "The Sparkle Keychain key must match SUPublicEDKey in the app." >&2
  exit 65
fi

app="$stage/Eirlo.app"
ditto "$product" "$app"
helper="$app/Contents/MacOS/EirloFanHelper"
watchdog="$app/Contents/MacOS/EirloWatchdog"
if (( community )); then
  info="$app/Contents/Info.plist"
  plutil -insert EirloCommunityBuild -bool YES "$info"
  plutil -replace SUAllowsAutomaticUpdates -bool YES "$info"
  plutil -insert SUAutomaticallyUpdate -bool YES "$info"
  codesign --force --timestamp=none --sign a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0 "$app"
  ./Scripts/verify-community.sh "$app"
else
  codesign --verify --deep --strict --verbose=2 \
    -R="anchor apple generic and identifier \"io.pelagia.eirlo\" and certificate leaf[subject.OU] = \"$team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" \
    "$app"
  daemon_signer="anchor apple generic and certificate leaf[subject.OU] = \"$team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
  codesign --verify --strict -R="identifier \"io.pelagia.eirlo.smcfanhelper\" and $daemon_signer" "$helper"
  codesign --verify --strict -R="identifier \"io.pelagia.eirlo.watchdog\" and $daemon_signer" "$watchdog"
fi
[[ "$(lipo -archs "$app/Contents/MacOS/Eirlo")" == arm64 ]]
[[ "$(lipo -archs "$helper")" == arm64 ]]
[[ "$(lipo -archs "$watchdog")" == arm64 ]]
[[ -f "$app/Contents/Resources/LICENSE" ]]
[[ -f "$app/Contents/Resources/ThirdPartyNotices.txt" ]]

if (( ! community )); then
  ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/notarization.zip"
  if ! xcrun notarytool submit "$stage/notarization.zip" --keychain-profile "$notary_profile" --wait --output-format json > "$stage/notary-result.json" ||
     [[ "$(plutil -extract status raw "$stage/notary-result.json")" != Accepted ]]; then
    cat "$stage/notary-result.json" >&2
    exit 65
  fi
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  syspolicy_check distribution "$app"
fi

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

"$root/Scripts/archive-source.sh" "$version" "$source_commit" "$packages" "$stage/release"

EIRLO_SPM_DIR="$packages" python3 Scripts/check-packages.py "$version" "$stage/release/Eirlo-$version.cdx.json"
(
  cd "$stage/release"
  for file in "Eirlo-$version-source.tar.gz" "Eirlo-$version.cdx.json"; do
    shasum -a 256 "$file" > "$file.sha256"
  done
)

# Add the installer only after Sparkle has selected and signed the ZIP.
ditto -x -k "$stage/release/$archive" "$stage/unpacked"
dmg_mode=--developer-id
if (( community )); then
  dmg_mode=--community
fi
./Scripts/package-dmg.sh "$stage/unpacked/Eirlo.app" "$stage/release" "$dmg_mode"
bash "$root/Scripts/render-cask.sh" "$version" "$sha" > "$stage/release/eirlo.rb"
ruby -c "$stage/release/eirlo.rb"
python3 -c 'import os, sys; os.rename(sys.argv[1], sys.argv[2])' "$stage/release" "$output"
echo "Verified release artifacts are in $output"
