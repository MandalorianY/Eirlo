#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

service=io.pelagia.eirlo.smcfanhelper
label="$service.local"
job="system/$label"
plist="/Library/LaunchDaemons/$label.plist"
conflicting_plist="/Library/LaunchDaemons/$service.plist"
helper_directory="/Library/PrivilegedHelperTools/$service"
helper="$helper_directory/EirloFanHelper"
lock="/var/run/$service.install"
journal="/private/var/db/$service.fans.plist"
installed_app="/Applications/Eirlo.app"

fail() {
    echo "$*" >&2
    exit 1
}

[[ $# -le 1 || ( $# == 2 && ( $1 == --allow-debug || $1 == --approve ) ) ]] ||
    fail "Usage: $0 [--approve [app path] | --uninstall | /path/to/Eirlo.app | --remove | --allow-debug /path/to/Debug/Eirlo.app]"
script_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
if [[ $# == 0 ]]; then
    macos=$(sw_vers -productVersion)
    [[ ${macos%%.*} -ge 26 && $(sysctl -in hw.optional.arm64) == 1 ]] ||
        fail "Eirlo requires macOS 26 or later on an Apple silicon Mac."
    [[ -x "$script_dir/Eirlo.app/Contents/MacOS/Eirlo" ]] ||
        fail "Extract the whole preview ZIP before running the installer."
fi
if [[ $EUID != 0 ]]; then
    exec sudo "$script_dir/$(basename -- "$0")" "$@"
fi
umask 077
mkdir "$lock" || fail "Another local helper installation is in progress."
trap 'rm -rf "$lock"' EXIT

code_hash() {
    codesign -d --verbose=4 -- "$1" 2>&1 | sed -n 's/^CDHash=//p'
}

verify_local_job() {
    [[ -f $plist ]] || fail "The local fan helper is not installed."
    local installed_label installed_helper
    installed_label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$plist" 2>/dev/null) ||
        fail "The installed fan helper is managed by another installer."
    installed_helper=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$plist" 2>/dev/null) ||
        fail "The installed fan helper is managed by another installer."
    [[ $installed_label == "$label" && $installed_helper == "$helper" ]] ||
        fail "The installed fan helper is managed by another installer."
}

verify_local_operator() {
    local operator
    operator=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:2' "$plist")
    [[ $operator =~ ^[1-9][0-9]*$ && ${SUDO_UID:-} == "$operator" ]] ||
        fail "Run sudo from the account that installed Eirlo."
}

verify_installed_app() {
    if [[ ! -e $installed_app && ! -L $installed_app ]]; then return 0; fi
    local installed_hash
    installed_hash=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:3' "$plist")
    [[ $installed_hash =~ ^[0-9a-f]{40}$ &&
        ! -L $installed_app && $(stat -f %u "$installed_app") == 0 &&
        $(code_hash "$installed_app") == "$installed_hash" ]] ||
        fail "The app in Applications does not match the installed helper."
}

helper_approval_status() {
    local approval_helper=$1
    shift
    # Use the installing account's session for both the status check and the Settings pane.
    launchctl asuser "$SUDO_UID" sudo -u "#$SUDO_UID" -- \
        "$approval_helper" --local-helper-approval "$@"
}

registered_helper_status() {
    local status attempt
    for ((attempt = 1; attempt <= 4; attempt++)); do
        status=$(helper_approval_status "$1") || return 1
        [[ $status == unregistered && $attempt -lt 4 ]] || break
        sleep 1
    done
    echo "$status"
}

bootstrap_local_helper() {
    local bootstrap_error
    if bootstrap_error=$(launchctl bootstrap system "$plist" 2>&1); then return 0; fi
    # Keep the installed files available to System Settings if approval is pending.
    if [[ $(registered_helper_status "$1") == requires-approval ]] || launchctl print "$job" >/dev/null 2>&1; then
        return 0
    fi
    echo "$bootstrap_error" >&2
    return 1
}

confirm_helper_approval() {
    local status
    status=$(registered_helper_status "$1") || status=unknown
    if [[ $status == requires-approval ]]; then
        echo "Allow EirloFanHelper under System Settings > General > Login Items & Extensions."
        if [[ -t 0 ]]; then
            helper_approval_status "$1" --open-settings >/dev/null || true
            if read -r -p 'Press Return after allowing EirloFanHelper. '; then
                status=$(registered_helper_status "$1") || status=unknown
            fi
        fi
    fi
    if [[ $status != enabled ]]; then
        echo 'Fan control is pending macOS approval. Run this installer with --approve to check again.' >&2
        return 1
    fi

    if ! launchctl print "$job" >/dev/null 2>&1; then
        launchctl bootstrap system "$plist" || true
        launchctl print "$job" >/dev/null 2>&1 || {
            echo 'macOS approved EirloFanHelper, but launchd has not loaded it. Run this installer with --approve to retry.' >&2
            return 1
        }
    fi
    echo 'EirloFanHelper is approved and loaded.'
}

stage_helper() {
    local app=$1 signer_requirement=${2:-}
    install -d -o root -g wheel -m 755 "$lock/bin"
    install -o root -g wheel -m 755 "$app/Contents/MacOS/EirloFanHelper" "$lock/bin/EirloFanHelper"
    install -o root -g wheel -m 755 "$app/Contents/MacOS/EirloWatchdog" "$lock/bin/EirloWatchdog"
    codesign --verify --strict -R="identifier \"$service\"$signer_requirement" "$lock/bin/EirloFanHelper"
    codesign --verify --strict -R="identifier \"io.pelagia.eirlo.watchdog\"$signer_requirement" "$lock/bin/EirloWatchdog"
}

system_control_confirmed() {
    [[ ! -e $journal && ! -L $journal ]] && return 0
    [[ -f $journal && ! -L $journal ]] &&
        [[ $(plutil -convert json -o - "$journal" 2>/dev/null) == '[]' ]]
}

stop_idle_job() {
    local job_info job_plist job_program attempt requested_recovery=0
    for ((attempt = 1; attempt <= 45; attempt++)); do
        if ! job_info=$(launchctl print "$job" 2>/dev/null); then
            system_control_confirmed ||
                fail "System fan control is unconfirmed and the recovery job is unavailable."
            return 0
        fi
        job_plist=$(awk '/^[[:space:]]*path = / { sub(/^[[:space:]]*path = /, ""); print; exit }' <<< "$job_info")
        job_program=$(awk '/^[[:space:]]*program = / { sub(/^[[:space:]]*program = /, ""); print; exit }' <<< "$job_info")
        [[ $job_plist == "$plist" && $job_program == "$helper" ]] ||
            fail "The loaded fan helper is managed by another installer."
        if grep -Eq '^[[:space:]]*pid = [1-9]' <<< "$job_info" || ! system_control_confirmed; then
            [[ $attempt != 45 ]] ||
                fail "The fan helper is active or System fan control is unconfirmed. Quit Eirlo and retry."
            if [[ $requested_recovery == 0 ]] && ! grep -Eq '^[[:space:]]*pid = [1-9]' <<< "$job_info"; then
                requested_recovery=1
                launchctl kickstart "$job" || true
            fi
            sleep 1
            continue
        fi
        launchctl bootout "$job"
        if ! system_control_confirmed; then
            launchctl bootstrap system "$plist"
            fail "System fan control became unconfirmed. The recovery job was reloaded."
        fi
        return 0
    done
}

restore_local_installation() {
    if [[ ! -e "$lock/daemon.plist" ]]; then
        mv -f "$lock/previous.plist" "$plist" || return 1
    fi
    if [[ ! -d "$lock/Eirlo.app" ]]; then
        mv "$installed_app" "$lock/failed-app" || return 1
    fi
    if [[ -d "$lock/previous-app" ]]; then
        mv "$lock/previous-app" "$installed_app" || return 1
    fi
    if [[ ! -d "$lock/bin" ]]; then
        mv "$helper_directory" "$lock/failed-bin" || return 1
    fi
    if [[ -d "$lock/previous-bin" ]]; then
        mv "$lock/previous-bin" "$helper_directory" || return 1
    fi
    bootstrap_local_helper "$helper"
}

replace_local_installation() {
    cp -p "$plist" "$lock/previous.plist"
    stop_idle_job
    # Keep the daemon plist at the same path throughout the upgrade so macOS can retain its approval.
    if mv "$helper_directory" "$lock/previous-bin" &&
        { [[ ! -d $installed_app ]] || mv "$installed_app" "$lock/previous-app"; } &&
        mv "$lock/bin" "$helper_directory" && mv "$lock/Eirlo.app" "$installed_app" &&
        mv -f "$lock/daemon.plist" "$plist" && bootstrap_local_helper "$helper"; then
        return 0
    fi
    if ! restore_local_installation; then
        trap - EXIT
        fail "Could not restore the previous Eirlo installation. Files were kept in $lock."
    fi
    fail "Could not update Eirlo. Restored the previous installation."
}

# Community releases sign the enclosing app, which seals the nested binaries.
verify_community_app() {
    local bundle=$1
    codesign --verify --deep --strict -R='identifier "io.pelagia.eirlo" and certificate leaf = H"a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0"' -- "$bundle"
    [[ $(plutil -extract EirloCommunityBuild raw "$bundle/Contents/Info.plist") == true ]] ||
        fail "Expected an Eirlo community release."
}

probe_updated_helper() {
    launchctl asuser "$SUDO_UID" sudo -u "#$SUDO_UID" -- \
        "$installed_app/Contents/MacOS/Eirlo" --check-update-connection
}

replace_helper_only() {
    stop_idle_job
    if ! mv "$helper_directory" "$lock/previous-bin"; then
        launchctl bootstrap system "$plist"
        fail "Could not move the previous helper."
    fi
    # Retain both copies for recovery if any rollback operation fails.
    trap - EXIT
    if mv "$lock/bin" "$helper_directory"; then
        if launchctl bootstrap system "$plist" && probe_updated_helper; then
            trap 'rm -rf "$lock"' EXIT
            return 0
        fi
        stop_idle_job
    fi
    if [[ -d $helper_directory ]]; then
        mv "$helper_directory" "$lock/failed-bin"
    fi
    mv "$lock/previous-bin" "$helper_directory"
    launchctl bootstrap system "$plist"
    trap 'rm -rf "$lock"' EXIT
    fail "Could not load the new helper. Restored the previous helper."
}

upgrade_community_helper() {
    local staged=$1 current=$EIRLO_UPDATE_FROM candidate=$EIRLO_UPDATE_TO watchdog_hash app_hash
    verify_local_job
    verify_local_operator
    [[ ! -L $plist && -d $helper_directory && ! -L $helper_directory &&
        $(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' "$plist") == --community-client ]] ||
        fail "Expected an installed community helper."
    [[ $current =~ ^[1-9][0-9]{0,8}$ && $candidate =~ ^[1-9][0-9]{0,8}$ ]] ||
        fail "Invalid helper build number."
    (( candidate > current )) || fail "Refusing to downgrade the helper."
    [[ ! -L $staged/Contents && ! -L $staged/Contents/MacOS &&
        ! -L $staged/Contents/MacOS/EirloFanHelper && ! -L $staged/Contents/MacOS/EirloWatchdog ]] ||
        fail "Expected embedded helper binaries, not symbolic links."
    verify_community_app "$staged"
    app_hash=$(code_hash "$staged")
    [[ $app_hash =~ ^[0-9a-f]{40}$ && $(code_hash "$installed_app") == "$app_hash" ]] ||
        fail "The installed app changed during the update."
    [[ $(plutil -extract EirloHelperProtocol raw "$staged/Contents/Info.plist") == 1 ]] ||
        fail "Unsupported app protocol."
    stage_helper "$staged"
    watchdog_hash=$(code_hash "$lock/bin/EirloWatchdog")
    [[ $watchdog_hash =~ ^[0-9a-f]{40}$ ]] || fail "Missing watchdog signature."
    # Recheck both actual binaries, not just version hints from the unprivileged process.
    codesign --verify --strict -R="identifier \"$service\" and info[CFBundleVersion] = \"$current\"" "$helper"
    codesign --verify --strict -R="info[CFBundleVersion] = \"$candidate\" and info[EirloHelperProtocol] = \"1\" and info[EirloWatchdogCDHash] = \"$watchdog_hash\"" "$lock/bin/EirloFanHelper"
    if launchctl print "system/$service" >/dev/null 2>&1; then
        fail "A conflicting fan helper is loaded."
    fi
    replace_helper_only
}

[[ ! -e $conflicting_plist && ! -L $conflicting_plist ]] ||
    fail "Remove the conflicting fan helper with its original installer first."

if [[ -n ${EIRLO_UPDATE_FROM:-} ]]; then
    [[ $# == 1 && -n ${EIRLO_UPDATE_TO:-} ]] || fail "Incomplete app update."
    upgrade_community_helper "$1"
    exit
fi

if [[ ${1:-} == --approve ]]; then
    verify_local_job
    verify_local_operator
    approval_helper="$helper"
    if [[ $# == 2 ]]; then
        approval_helper="$2/Contents/MacOS/EirloFanHelper"
    elif [[ -x "$script_dir/Eirlo.app/Contents/MacOS/EirloFanHelper" ]]; then
        approval_helper="$script_dir/Eirlo.app/Contents/MacOS/EirloFanHelper"
    fi
    codesign --verify --strict -R="identifier \"$service\"" -- "$approval_helper"
    if ! launchctl print "$job" >/dev/null 2>&1; then
        bootstrap_local_helper "$approval_helper"
    fi
    confirm_helper_approval "$approval_helper"
    exit
fi

if [[ ${1:-} == --allow-debug ]]; then
    [[ $# == 2 ]] || fail "Pass the signed Debug app to --allow-debug."
    verify_local_job
    [[ $(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:1' "$plist") == --local-client ]] ||
        fail "Debug authorization is only available for local previews."
    operator=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:2' "$plist")
    [[ ${SUDO_UID:-} == "$operator" ]] || fail "Run sudo from the account that installed Eirlo."
    app=$2
    requirement='anchor apple generic and identifier "io.pelagia.eirlo"'
    codesign --verify --deep --strict -R="$requirement" -- "$app"
    codesign -d --extract-certificates="$lock/cert" -- "$app"
    fingerprint=$(shasum "$lock/cert0" | awk '{print $1}')
    [[ $fingerprint =~ ^[0-9a-f]{40}$ ]] || fail "Could not identify the development certificate."
    stage_helper "$app" " and anchor apple generic and certificate leaf = H\"$fingerprint\""
    cp -p "$plist" "$lock/daemon.plist"
    if /usr/libexec/PlistBuddy -c 'Print :ProgramArguments:4' "$lock/daemon.plist" >/dev/null 2>&1; then
        /usr/libexec/PlistBuddy -c "Set :ProgramArguments:4 $fingerprint" "$lock/daemon.plist"
    else
        /usr/libexec/PlistBuddy -c "Add :ProgramArguments:4 string $fingerprint" "$lock/daemon.plist"
    fi
    plutil -lint "$lock/daemon.plist"
    cp -p "$plist" "$lock/previous.plist"
    stop_idle_job
    if ! mv "$helper_directory" "$lock/previous-bin"; then
        launchctl bootstrap system "$plist"
        fail "Could not move the previous helper."
    fi
    if ! mv "$lock/bin" "$helper_directory" || ! mv "$lock/daemon.plist" "$plist" ||
        ! launchctl bootstrap system "$plist"; then
        if [[ -d $helper_directory ]]; then
            mv "$helper_directory" "$lock/failed-bin"
        fi
        if [[ -d $lock/previous-bin ]]; then
            mv "$lock/previous-bin" "$helper_directory"
        fi
        mv "$lock/previous.plist" "$plist"
        launchctl bootstrap system "$plist"
        fail "Could not authorize Debug. Restored the previous helper."
    fi
    echo "Debug builds signed by this certificate can now use the local fan helper."
    exit
fi

if [[ ${1:-} == --remove || ${1:-} == --uninstall ]]; then
    verify_local_job
    if [[ $1 == --uninstall ]]; then verify_installed_app; fi
    stop_idle_job
    if [[ -e $helper_directory || -L $helper_directory ]]; then
        mv "$helper_directory" "$lock/removed-bin"
    fi
    if [[ $1 == --uninstall && -d $installed_app ]] && ! mv "$installed_app" "$lock/Eirlo.app"; then
        if [[ -e $lock/removed-bin || -L $lock/removed-bin ]]; then
            mv "$lock/removed-bin" "$helper_directory"
            launchctl bootstrap system "$plist"
        fi
        fail "Could not remove Eirlo."
    fi
    rm -f "$plist"
    echo "Local fan helper removed."
    exit
fi

[[ ${SUDO_UID:-} =~ ^[1-9][0-9]*$ ]] || fail "Run sudo from the account that will use Eirlo."
replacing=0
if [[ $# == 0 && -f $plist && ! -L $plist ]]; then
    verify_local_job
    verify_local_operator
    verify_installed_app
    [[ -d $helper_directory && ! -L $helper_directory ]] || fail "The previous local helper is incomplete."
    if pgrep -f '^/Applications/Eirlo[.]app/Contents/MacOS/Eirlo([[:space:]]|$)' >/dev/null; then
        fail "Quit Eirlo before updating it."
    fi
    replacing=1
else
    [[ ! -e $plist && ! -L $plist && ! -e $helper_directory && ! -L $helper_directory ]] ||
        fail "Remove the previous local helper with --remove first."
fi
if launchctl print "system/$service" >/dev/null 2>&1; then
    fail "Select System, quit Eirlo, and disable the existing fan helper in Login Items first."
fi

app=${1:-"$script_dir/Eirlo.app"}
[[ -x $app/Contents/MacOS/Eirlo ]] || fail "Expected the path to a built Eirlo.app."
if [[ $# == 0 ]]; then
    [[ $replacing == 1 || ( ! -e $installed_app && ! -L $installed_app ) ]] ||
        fail "Move the existing Eirlo.app out of Applications before installing."
    ditto --noacl "$app" "$lock/Eirlo.app"
    app="$lock/Eirlo.app"
    chown -RP root:wheel "$app"
    chmod -R go-w "$app"
fi
codesign --verify --deep --strict -R='identifier "io.pelagia.eirlo"' -- "$app"
client_mode=--local-client
if [[ $(plutil -extract EirloCommunityBuild raw "$app/Contents/Info.plist" 2>/dev/null || true) == true ]]; then
    verify_community_app "$app"
    client_mode=--community-client
fi
cdhash=$(code_hash "$app")
[[ $cdhash =~ ^[0-9a-f]{40}$ ]] || fail "Could not read the app's code signature hash."

[[ -d /Library/PrivilegedHelperTools ]] || install -d -o root -g wheel /Library/PrivilegedHelperTools
stage_helper "$app"

cat > "$lock/daemon.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$label</string>
    <key>ProgramArguments</key>
    <array>
        <string>$helper</string>
        <string>$client_mode</string>
        <string>$SUDO_UID</string>
        <string>$cdhash</string>
    </array>
    <key>MachServices</key>
    <dict>
        <key>$service</key>
        <true/>
    </dict>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
</dict>
</plist>
PLIST
plutil -lint "$lock/daemon.plist"
chmod 644 "$lock/daemon.plist"
chown root:wheel "$lock/daemon.plist"
if [[ $replacing == 1 ]]; then
    replace_local_installation
    confirm_helper_approval "$helper" || true
    echo "Eirlo updated in Applications. Open it from Finder."
    exit
fi
# launchd can retain the local job after its files have been removed.
stop_idle_job
if [[ $# == 0 ]]; then
    mv "$app" "$installed_app"
fi
if ! mv "$lock/bin" "$helper_directory" || ! mv "$lock/daemon.plist" "$plist" ||
    ! bootstrap_local_helper "$helper"; then
    if [[ $# == 0 ]]; then
        mv "$installed_app" "$lock/Eirlo.app"
    fi
    if [[ -d $helper_directory ]]; then
        mv "$helper_directory" "$lock/failed-bin"
    fi
    rm -f "$plist"
    fail "Could not install the local fan helper."
fi
# The app and helper files are installed even if the administrator defers approval.
confirm_helper_approval "$helper" || true
if [[ $# == 0 ]]; then
    echo "Eirlo installed in Applications. Open it from Finder."
else
    echo "Local fan helper installed. Open the same Eirlo.app as your normal user."
fi
