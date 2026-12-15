#!/bin/bash
# Test with the pinned Sparkle CLI and an ephemeral fixture, never the release Keychain.
set -euo pipefail
signer="${EIRLO_SPM_DIR:-$PWD/.derived-package/SourcePackages}/artifacts/sparkle/Sparkle/bin/sign_update"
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
printf 'test archive' > test.zip
attributes=$("$signer" --ed-key-file test-key test.zip)
url=https://example.invalid/test.zip
cat > feed.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
<channel><item><enclosure url="$url" $attributes /></item></channel>
</rss>
XML
"$signer" --ed-key-file test-key feed.xml
xcrun swiftc "$verifier" -o verify
./verify feed.xml test.zip "$url"
printf 'changed data' > test.zip
if ./verify feed.xml test.zip "$url"; then echo "Accepted modified archive" >&2; exit 1; fi
printf 'test archive' > test.zip
sed 's/<item>/<item >/' feed.xml > modified.xml
if ./verify modified.xml test.zip "$url"; then echo "Accepted modified feed" >&2; exit 1; fi
echo "Rejected modified archive and feed."
