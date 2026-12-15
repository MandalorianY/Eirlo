#!/bin/bash
# Reuse the disk image that passed the tag's CI run. Never re-build in the draft job.
set -euo pipefail
tag=$1
output=$2
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
version=${tag#v}
commit=$(git rev-parse HEAD)
if [[ ${GITHUB_EVENT_NAME:-push} != workflow_dispatch ]]; then
    test "$(git rev-parse "refs/tags/$tag^{commit}")" = "$commit"
fi
git diff --exit-code HEAD --
package=.derived-package
info="$package/Build/Products/Release/Eirlo.app/Contents/Info.plist"
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
build=$(awk -F '"' '/CURRENT_PROJECT_VERSION:/ {print $2}' project.yml)
test "$(plutil -extract CFBundleVersion raw "$info")" = "$build"
test "$(plutil -extract EirloUpdatesEnabled raw "$info")" = NO
(cd "$package" && shasum -a 256 -c Eirlo-local-arm64.dmg.sha256)

mkdir "$output"
image="Eirlo-$version-arm64.dmg"
source="Eirlo-$version-source.tar.gz"
sbom="Eirlo-$version.cdx.json"
python3 Scripts/check-packages.py "$version" "$output/$sbom"
cp "$package/Eirlo-local-arm64.dmg" "$output/$image"
./Scripts/archive-source.sh "$version" "$commit" "${EIRLO_SPM_DIR:-$package/SourcePackages}" "$output"
(
    cd "$output"
    for file in "$image" "$source" "$sbom"; do
        shasum -a 256 "$file" > "$file.sha256"
        shasum -a 256 -c "$file.sha256"
    done
)
