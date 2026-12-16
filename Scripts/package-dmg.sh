#!/bin/bash
# A local transport for the ad hoc build, never a Sparkle release.
set -euo pipefail

app=$1
output=$2
image=Eirlo-local-arm64.dmg
stage=$(mktemp -d "$output/dmg.XXXXXX")
mount="$stage/mount"
mounted=false
cleanup() {
    if $mounted; then
        hdiutil detach "$mount" -quiet || { echo "Eject $mount before removing $stage" >&2; return 1; }
    fi
    rm -rf "$stage"
}
trap cleanup EXIT

codesign -dv "$app" 2>&1 | grep -Fx 'Signature=adhoc'
test "$(plutil -extract EirloUpdatesEnabled raw "$app/Contents/Info.plist")" = NO
mkdir "$stage/payload" "$mount"
ditto "$app" "$stage/payload/Eirlo.app"
ln -s /Applications "$stage/payload/Applications"
cat > "$stage/payload/Read Me.txt" <<'NOTE'
Eirlo — local build · Apple silicon · macOS 26 or later

This copy is ad hoc signed, not Developer ID signed or notarized.
Only use a build you made yourself. macOS may block downloaded copies.
Do not disable macOS security checks.

On a clean test Mac, copy Eirlo to Applications and eject this disk.
Do not replace an existing Eirlo installation with this build.
This build uses real hardware. Launch Eirlo from Applications.
On a Mac with fans, choose Install Helper in Quick start to request
administrator approval. Live updates are disabled.
NOTE

hdiutil create -quiet -volname "Eirlo Local" -fs HFS+ -format UDZO \
    -srcfolder "$stage/payload" "$stage/$image"
hdiutil verify -quiet "$stage/$image"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$stage/$image"
mounted=true
test "$(readlink "$mount/Applications")" = /Applications
cmp "$stage/payload/Read Me.txt" "$mount/Read Me.txt"
cmp Scripts/install-local-helper.sh "$mount/Eirlo.app/Contents/Resources/install-local-helper.sh"
codesign --verify --deep --strict "$mount/Eirlo.app"
diff -qr --no-dereference "$stage/payload/Eirlo.app" "$mount/Eirlo.app"
hdiutil detach -quiet "$mount"
mounted=false

(cd "$stage" && shasum -a 256 "$image" > "$image.sha256")
mv -f "$stage/$image" "$stage/$image.sha256" "$output"
echo "Verified local DMG (not notarized): $output/$image"
