#!/bin/bash
# Export only committed source, including the Swift package revisions in the tagged lockfile.
set -euo pipefail

version=$1
commit=$2
packages=$3
output=$4
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $commit =~ ^[0-9a-f]{40}$ ]]
name="Eirlo-$version-source"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
tree="$stage/$name"
mkdir -p "$tree/Dependencies"
git archive --prefix=Eirlo/ "$commit" | tar -xf - -C "$tree"
printf 'Eirlo %s\n' "$commit" > "$tree/Revisions.txt"
lock="$tree/Eirlo/Eirlo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
jq -e '.pins | length == 3' "$lock" >/dev/null || {
    echo "Review the source archive package list against Package.resolved." >&2
    exit 1
}
for package in Sparkle macos-smc-fan swift-log; do
    checkout="$packages/checkouts/$package"
    revision=$(jq -er --arg name "$package" '.pins[] | select(.identity == ($name | ascii_downcase)) | .state.revision' "$lock")
    if [[ "$(git -C "$checkout" rev-parse HEAD)" != "$revision" ]]; then
        echo "Package checkout does not match the pinned revision: $package" >&2
        exit 1
    fi
    git -C "$checkout" archive --prefix="Dependencies/$package/" "$revision" | tar -xf - -C "$tree"
    printf '%s %s\n' "$package" "$revision" >> "$tree/Revisions.txt"
done
COPYFILE_DISABLE=1 tar -czf "$output/$name.tar.gz" -C "$stage" "$name"
tar -tzf "$output/$name.tar.gz" >/dev/null
