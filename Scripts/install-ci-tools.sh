#!/bin/bash
set -euo pipefail

# Local preflight and Actions use identical archives. Cache the downloads, not the trust decision.
tools="${1:-${RUNNER_TEMP:?}}"
mkdir -p "$tools"
cd "$tools"

install_zip() {
    local url=$1 checksum=$2 destination=$3
    local archive="$checksum.zip"
    if [[ ! -f "$archive" ]]; then
        curl -fsSL --retry 3 "$url" -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    if ! echo "$checksum  $archive" | shasum -a 256 -c; then
        rm -f "$archive"
        exit 1
    fi
    unzip -qo "$archive" -d "$destination"
}

install_zip https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip \
    85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b .
install_zip https://github.com/realm/SwiftLint/releases/download/0.65.1/portable_swiftlint.zip \
    c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0 swiftlint-bin

if [[ $# == 0 ]]; then
    printf '%s\n' "$PWD/xcodegen/bin" "$PWD/swiftlint-bin" >> "${GITHUB_PATH:?}"
fi
