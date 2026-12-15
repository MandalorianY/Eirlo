#!/bin/zsh

set -euo pipefail

if [[ $# -ne 2 || ! -d "$1" || "$2" != https://* ]]; then
  echo "Usage: $0 <release-directory> <versioned-https-download-prefix>" >&2
  exit 64
fi

release_directory="${1:A}"
download_url_prefix="${2%/}/"
sparkle_bin_directory="${SPARKLE_BIN_DIR:-${0:A:h:h}/.derived-distribution/SourcePackages/artifacts/sparkle/Sparkle/bin}"
generate_appcast="$sparkle_bin_directory/generate_appcast"

if [[ ! -x "$generate_appcast" ]]; then
  echo "Sparkle tools are missing. Build the release first or set SPARKLE_BIN_DIR." >&2
  exit 69
fi

"$generate_appcast" \
  --account "${EIRLO_SPARKLE_ACCOUNT:-io.pelagia.eirlo}" \
  --download-url-prefix "$download_url_prefix" \
  --link "https://github.com/MandalorianY/Eirlo" \
  --maximum-versions 1 \
  --maximum-deltas 0 \
  -o "$release_directory/appcast.xml" \
  "$release_directory"
