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
sha=$(cd "$stage" && shasum -a 256 "$archive" | tee "$archive.sha256" | awk '{print $1}')

cat > "$stage/eirlo-preview.rb" <<CASK
cask "eirlo-preview" do
  version "$version,$build"
  sha256 "$sha"

  url "https://github.com/MandalorianY/Eirlo/releases/download/v#{version.csv.first}-preview.#{version.csv.second}/$archive"
  name "Eirlo Preview"
  desc "Menu bar temperature monitor and fan controller for Apple silicon Macs"
  homepage "https://github.com/MandalorianY/Eirlo"

  depends_on arch: :arm64, macos: :tahoe
  conflicts_with cask: "eirlo"

  installer script: {
    executable: "Install Eirlo.command",
    sudo:       true,
  }

  uninstall quit:   "io.pelagia.eirlo",
            script: {
              executable: "Install Eirlo.command",
              args:       ["--uninstall"],
              sudo:       true,
            }
end
CASK
ruby -c "$stage/eirlo-preview.rb"
mv -f "$stage/$archive" "$stage/$archive.sha256" "$stage/eirlo-preview.rb" "$output"
echo "Preview ZIP and cask: $output (release tag v$version-preview.$build)"
