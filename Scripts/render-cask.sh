#!/bin/bash
# Render the same cask for offline validation and the notarized ZIP.
set -euo pipefail
version=${1:-}
sha=${2:-}
if [[ $# != 2 || ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! $sha =~ ^[0-9a-f]{64}$ ]]; then
    echo "Usage: $0 MAJOR.MINOR.PATCH ZIP_SHA256" >&2
    exit 64
fi
cat <<CASK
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

  uninstall quit:   "io.pelagia.eirlo",
            script: {
              executable: "/bin/sh",
              args:       ["-c", <<~SH.chomp],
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
