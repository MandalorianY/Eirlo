#!/bin/bash
# Test with the pinned Sparkle CLI and an ephemeral fixture, never the release Keychain.
set -euo pipefail
root="$PWD"
bin="${EIRLO_SPM_DIR:-$PWD/.derived-package/SourcePackages}/artifacts/sparkle/Sparkle/bin"
bin=$(cd "$bin" && pwd)
verifier="$PWD/Scripts/verify-update.swift"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
cd "$stage"
mkdir Eirlo
xcrun swift - <<'SWIFT'
import CryptoKit
import Foundation

let key = Curve25519.Signing.PrivateKey()
try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: URL(fileURLWithPath: "test-key"))
let info = ["SUPublicEDKey": key.publicKey.rawRepresentation.base64EncodedString()]
try PropertyListEncoder().encode(info).write(to: URL(fileURLWithPath: "Eirlo/Info.plist"))
SWIFT
# Exercise a real appcast without installing, launching or changing the original build.
ditto -x -k "$root/.derived-package/Eirlo-preview-arm64.zip" unpack
app=unpack/Eirlo.app
info="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
plutil -replace SUPublicEDKey -string "$(plutil -extract SUPublicEDKey raw Eirlo/Info.plist)" "$info"
codesign -f -s - "$app"
if "$root/Scripts/verify-community.sh" "$app" >/dev/null 2>&1; then
    echo "Accepted an ad hoc build as a community release" >&2
    exit 1
fi
mkdir release
archive="release/Eirlo-$version.zip"
ditto -c -k --keepParent "$app" "$archive"
url="https://example.invalid/Eirlo-$version.zip"
"$bin/generate_appcast" --ed-key-file test-key --download-url-prefix https://example.invalid/ \
    --maximum-versions 1 --maximum-deltas 0 -o release/appcast.xml release
xcrun swiftc "$verifier" -o verify
./verify release/appcast.xml "$archive" "$url"

sha=$(shasum -a 256 "$archive" | awk '{print $1}')
bash "$root/Scripts/render-cask.sh" "$version" "$sha" > eirlo.rb
ruby -c eirlo.rb
grep -Fxq "  sha256 \"$sha\"" eirlo.rb
grep -Fxq "  version \"$version\"" eirlo.rb
if bash "$root/Scripts/render-cask.sh" "$version" invalid >/dev/null 2>&1; then
    echo "Accepted invalid cask checksum" >&2
    exit 1
fi

sed 's/example.invalid/example.changed/' release/appcast.xml > modified.xml
if ./verify modified.xml "$archive" "$url"; then echo "Accepted modified feed" >&2; exit 1; fi
printf 'X' | dd of="$archive" bs=1 count=1 conv=notrunc 2>/dev/null
if ./verify release/appcast.xml "$archive" "$url"; then echo "Accepted modified archive" >&2; exit 1; fi
echo "Rejected modified archive and feed."
