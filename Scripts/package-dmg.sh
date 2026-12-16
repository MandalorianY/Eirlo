#!/bin/bash
# Previews stay ad hoc. Release images wrap the app extracted from the verified ZIP.
set -euo pipefail

app=$1
output=$2
mode=${3:---preview}
info="$app/Contents/Info.plist"
case "$mode" in
    --preview)
        codesign -dv "$app" 2>&1 | grep -Fx 'Signature=adhoc'
        test "$(plutil -extract EirloUpdatesEnabled raw "$info")" = NO
        image=Eirlo-local-arm64.dmg
        volume="Eirlo Local"
        ;;
    --community|--developer-id)
        version=$(plutil -extract CFBundleShortVersionString raw "$info")
        [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
        test "$(plutil -extract EirloUpdatesEnabled raw "$info")" = YES
        image="Eirlo-$version-arm64.dmg"
        volume="Eirlo $version"
        if [[ $mode == --community ]]; then
            ./Scripts/verify-community.sh "$app"
            signer=a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0
        else
            xcrun stapler validate "$app"
            syspolicy_check distribution "$app"
            signer=${EIRLO_DEVELOPER_ID:?Missing Developer ID}
        fi
        ;;
    *) echo "Unknown DMG mode: $mode" >&2; exit 64 ;;
esac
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

mkdir "$stage/payload" "$mount"
ditto "$app" "$stage/payload/Eirlo.app"
ln -s /Applications "$stage/payload/Applications"
if [[ $mode == --preview ]]; then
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
fi

hdiutil create -quiet -volname "$volume" -fs HFS+ -format UDZO \
    -srcfolder "$stage/payload" "$stage/$image"
if [[ $mode != --preview ]]; then
    id=io.pelagia.eirlo.diskimage
    if [[ $mode == --community ]]; then
        codesign --timestamp=none --sign "$signer" -i "$id" "$stage/$image"
        codesign --verify --strict -R="identifier \"$id\" and certificate leaf = H\"$signer\"" "$stage/$image"
    else
        codesign --timestamp --sign "$signer" -i "$id" "$stage/$image"
        xcrun notarytool submit "$stage/$image" --keychain-profile "${EIRLO_NOTARY_PROFILE:?}" --wait
        xcrun stapler staple "$stage/$image"
        xcrun stapler validate "$stage/$image"
        codesign --verify --strict "$stage/$image"
    fi
fi
hdiutil verify -quiet "$stage/$image"
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$stage/$image"
mounted=true
test "$(readlink "$mount/Applications")" = /Applications
if [[ $mode == --preview ]]; then cmp "$stage/payload/Read Me.txt" "$mount/Read Me.txt"; fi
cmp Scripts/install-local-helper.sh "$mount/Eirlo.app/Contents/Resources/install-local-helper.sh"
codesign --verify --deep --strict "$mount/Eirlo.app"
diff -qr --no-dereference "$stage/payload/Eirlo.app" "$mount/Eirlo.app"
hdiutil detach -quiet "$mount"
mounted=false

(cd "$stage" && shasum -a 256 "$image" > "$image.sha256")
mv -f "$stage/$image" "$stage/$image.sha256" "$output"
echo "Verified DMG ($mode): $output/$image"
