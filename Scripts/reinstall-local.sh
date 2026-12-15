#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
make package

stage=$(mktemp -d "${TMPDIR:-/tmp}/eirlo-reinstall.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto -x -k .derived-package/Eirlo-preview-arm64.zip "$stage"
app="$stage/Eirlo.app"
installer="$stage/Install Eirlo.command"
codesign --verify --deep --strict -R='identifier "io.pelagia.eirlo"' "$app"

installed_app=/Applications/Eirlo.app
process_pattern='^/Applications/Eirlo[.]app/Contents/MacOS/Eirlo([[:space:]]|$)'
if pgrep -f "$process_pattern" >/dev/null; then
    osascript -e 'tell application "/Applications/Eirlo.app" to quit'
fi
for ((attempt = 0; attempt < 45; attempt++)); do
    if ! pgrep -f "$process_pattern" >/dev/null; then break; fi
    sleep 1
done
if pgrep -f "$process_pattern" >/dev/null; then
    echo "Eirlo has not finished quitting. The installed app and helper were left in place." >&2
    exit 1
fi

sudo "$installer"
expected_hash=$(codesign -d --verbose=4 "$app" 2>&1 | sed -n 's/^CDHash=//p')
installed_hash=$(codesign -d --verbose=4 "$installed_app" 2>&1 | sed -n 's/^CDHash=//p')
[[ -n $expected_hash && $expected_hash == "$installed_hash" ]] || {
    echo "The installed app does not match the rebuilt preview." >&2
    exit 1
}
echo "Installed rebuilt Eirlo ($installed_hash)."
open "$installed_app"
