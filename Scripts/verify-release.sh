#!/bin/bash
# Verify what a user can download. Do not run any downloaded code or use signing credentials.
set -euo pipefail
cd "$(dirname "$0")/.."

site=https://mandaloriany.github.io/Eirlo
feed=docs/appcast.xml
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

fetch() {
    curl -q --proto '=https' --proto-redir '=https' --fail --silent --show-error \
        --location --retry 2 --max-time 90 --output "$2" "$1"
}

if [[ $# == 0 ]]; then
    version=$(xmllint --nonet --xpath "string(/rss/channel/item/*[local-name()='shortVersionString'])" "$feed")
    tag="v$version"
elif [[ $# == 2 && $1 == --assets ]]; then
    tag=$2
    version=${tag#v}
else
    echo "Usage: $0 [--assets vMAJOR.MINOR.PATCH]" >&2
    exit 64
fi
if [[ ! $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Expected a stable version tag or a populated appcast." >&2
    exit 65
fi

url="https://github.com/MandalorianY/Eirlo/releases/download/$tag"
archive="Eirlo-$version.zip"
source="Eirlo-$version-source"
fetch "$url/$archive.sha256" "$stage/checksum"
fetch "$url/$archive" "$stage/$archive"
(cd "$stage" && shasum -a 256 "$archive" > actual && diff -u checksum actual)

if [[ $# == 0 ]]; then
    # Pages can lag behind a push. Never accept an older feed for a new release.
    for attempt in {1..15}; do
        if fetch "$site/appcast.xml" "$stage/feed" && cmp -s "$feed" "$stage/feed"; then break; fi
        if [[ $attempt == 15 ]]; then echo "Pages does not serve the committed appcast." >&2; exit 1; fi
        sleep 15
    done
    fetch "$site/" "$stage/index"
    grep -q 'Eirlo' "$stage/index"
    xcrun swift Scripts/verify-update.swift "$feed" "$stage/$archive" "$url/$archive"
fi

# Authenticate community downloads before passing untrusted ZIP bytes to ditto.
if [[ $# == 2 ]] && grep -Fxq "$version" Scripts/community-versions.txt; then
    fetch "$url/appcast.xml" "$stage/release-feed"
    xcrun swift Scripts/verify-update.swift "$stage/release-feed" "$stage/$archive" "$url/$archive"
fi

ditto -x -k "$stage/$archive" "$stage/unpacked"
app="$stage/unpacked/Eirlo.app"
info="$app/Contents/Info.plist"
if grep -Fxq "$version" Scripts/community-versions.txt; then
    ./Scripts/verify-community.sh "$app"
else
    codesign --verify --deep --strict \
        -R='anchor apple generic and identifier "io.pelagia.eirlo" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' "$app"
    xcrun stapler validate "$app"
    syspolicy_check distribution "$app"
fi
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
test "$(plutil -extract EirloUpdatesEnabled raw "$info")" = YES
test "$(plutil -extract SUFeedURL raw "$info")" = "$site/appcast.xml"
test "$(plutil -extract SUPublicEDKey raw "$info")" = "$(plutil -extract SUPublicEDKey raw Eirlo/Info.plist)"
if [[ $# == 0 ]]; then
    test "$(plutil -extract CFBundleVersion raw "$info")" = \
        "$(xmllint --nonet --xpath "string(/rss/channel/item/*[local-name()='version'])" "$feed")"
fi
for file in "$source.tar.gz" "Eirlo-$version.cdx.json"; do
    fetch "$url/$file" "$stage/$file"
    fetch "$url/$file.sha256" "$stage/$file.sha256"
    (cd "$stage" && shasum -a 256 "$file" | diff -u "$file.sha256" -)
done
jq -e --arg version "$version" '.bomFormat=="CycloneDX" and .metadata.component.version==$version and (.components|length)>0' "$stage/Eirlo-$version.cdx.json"
if [[ $# == 2 ]]; then
    tar -xOzf "$stage/$source.tar.gz" "$source/Revisions.txt" | grep -Fx "Eirlo $(git rev-parse "$tag^{commit}")"
fi
tar -tzf "$stage/$source.tar.gz" > "$stage/files"
for path in Revisions.txt Eirlo/project.yml Dependencies/{Sparkle,macos-smc-fan,swift-log}/Package.swift; do
    grep -Fx "$source/$path" "$stage/files"
done
echo "Verified public release assets for $tag."
