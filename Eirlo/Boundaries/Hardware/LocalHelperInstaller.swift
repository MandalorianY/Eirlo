import Foundation
import Security

/// Only called on explicit user action in a local ad hoc build. Never run a
/// user-writable installer as root: stage and verify the running app's exact seal.
enum LocalHelperInstaller {
    static func install() async throws {
        guard Bundle.main.bundlePath == "/Applications/Eirlo.app", getuid() != 0 else {
            throw HardwareGatewayError.privilegedHelperRequired
        }
        try await Task.detached(priority: .userInitiated) {
            var code: SecCode?
            var staticCode: SecStaticCode?
            var info: CFDictionary?
            guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
                  SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
                  SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess,
                  let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data,
                  let command = command(hash: hash, user: getuid()) else {
                throw HardwareGatewayError.privilegedHelperRequired
            }

            // Pass data separately from the AppleScript. macOS owns the password dialog.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", """
                on run argv
                    do shell script (item 1 of argv) with administrator privileges with prompt (item 2 of argv)
                end run
                """, command, String(localized: "Eirlo needs permission to install its fan control helper.")]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw HardwareGatewayError.privilegedHelperRequired }
        }.value
    }

    static func command(hash: Data, user: uid_t) -> String? {
        guard hash.count == 20, user > 0 else { return nil }
        let digest = hash.map { String(format: "%02x", $0) }.joined()
        return """
        set -eu
        umask 077
        stage=$(/usr/bin/mktemp -d /private/var/run/eirlo.XXXXXXXX)
        trap '/bin/rm -rf "$stage"' EXIT
        app="$stage/Eirlo.app"
        /usr/bin/ditto --noacl /Applications/Eirlo.app "$app"
        script="$app/Contents/Resources/install-local-helper.sh"
        test -f "$script" && test ! -L "$script" || exit 1
        /usr/bin/codesign --verify --deep --strict -R='identifier "io.pelagia.eirlo" and cdhash H"\(digest)"' "$app"
        /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin SUDO_UID=\(user) /bin/bash "$script" "$app"
        """
    }
}
