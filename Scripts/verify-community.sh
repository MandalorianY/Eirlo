#!/bin/bash
# Check the pinned publisher, not a certificate supplied by the download.
set -euo pipefail
app=$1
info="$app/Contents/Info.plist"
codesign --verify --deep --strict -R='identifier "io.pelagia.eirlo" and certificate leaf = H"a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0"' "$app"
for key in EirloCommunityBuild SUEnableAutomaticChecks SUAllowsAutomaticUpdates SUAutomaticallyUpdate SURequireSignedFeed SUVerifyUpdateBeforeExtraction; do
    test "$(plutil -extract "$key" raw "$info")" = true
done
test "$(plutil -extract EirloUpdatesEnabled raw "$info")" = YES
test "$(plutil -extract SUPublicEDKey raw "$info")" = "$(plutil -extract SUPublicEDKey raw Eirlo/Info.plist)"
test "$(plutil -extract SUFeedURL raw "$info")" = https://mandaloriany.github.io/Eirlo/appcast.xml
test "$(lipo -archs "$app/Contents/MacOS/Eirlo")" = arm64
test -f "$app/Contents/Resources/install-local-helper.sh"
