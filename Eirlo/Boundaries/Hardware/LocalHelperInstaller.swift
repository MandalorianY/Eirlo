import Foundation
import Security

/// Initial setup and community updates share the same authorization boundary. Never run a
/// user-writable installer as root: stage and verify the running app's exact seal.
enum LocalHelperInstaller {
    struct Update: Equatable, Sendable {
        let installed: Int
        let bundled: Int

        static func plan(installed: [String: Any], bundled: [String: Any]) throws -> Update? {
            guard let old = installed["CFBundleVersion"] as? String, let current = Int(old),
                  let new = bundled["CFBundleVersion"] as? String, let next = Int(new),
                  (1...999_999_999).contains(current), (1...999_999_999).contains(next),
                  String(current) == old, String(next) == new,
                  bundled["EirloHelperProtocol"] as? String == "1",
                  installed["EirloHelperProtocol"] as? String == "1" ||
                    (installed["EirloHelperProtocol"] == nil && current <= 2)
            else { throw HardwareGatewayError.fanControlHelperUnavailable }
            return next > current ? Update(installed: current, bundled: next) : nil
        }
    }

    static func pendingUpdate() async throws -> Update? {
        guard Bundle.main.object(forInfoDictionaryKey: "EirloCommunityBuild") as? Bool == true,
              Bundle.main.bundlePath == "/Applications/Eirlo.app" else { return nil }
        return try await Task.detached(priority: .userInitiated) {
            let job = URL(fileURLWithPath: eirloLocalHelperPlistPath)
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: job), format: nil)
            let path = "/Library/PrivilegedHelperTools/\(eirloHelperBundleID)/EirloFanHelper"
            guard let args = (plist as? [String: Any])?["ProgramArguments"] as? [String],
                  args.prefix(3).elementsEqual([path, "--community-client", String(getuid())])
            else { return nil }
            let local = URL(fileURLWithPath: path)
            let embedded = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/EirloFanHelper")
            guard let installed = CFBundleCopyInfoDictionaryForURL(local as CFURL) as? [String: Any],
                  let bundled = CFBundleCopyInfoDictionaryForURL(embedded as CFURL) as? [String: Any]
            else { throw HardwareGatewayError.fanControlHelperUnavailable }
            return try Update.plan(installed: installed, bundled: bundled)
        }.value
    }

    static func install(update: Update? = nil) async throws {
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
                  let command = command(hash: hash, user: getuid(), update: update) else {
                throw HardwareGatewayError.privilegedHelperRequired
            }

            // Pass data separately from the AppleScript. macOS owns the password dialog.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            let prompt = update == nil
                ? String(localized: "Eirlo needs permission to install its fan control helper.")
                : String(localized: "Eirlo needs permission to finish updating its fan control helper.")
            process.arguments = ["-e", """
                on run argv
                    do shell script (item 1 of argv) with administrator privileges with prompt (item 2 of argv)
                end run
                """, command, prompt]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw HardwareGatewayError.privilegedHelperRequired }
        }.value
    }

    static func command(hash: Data, user: uid_t, update: Update? = nil) -> String? {
        guard hash.count == 20, user > 0 else { return nil }
        let digest = hash.map { String(format: "%02x", $0) }.joined()
        let environment = update.map { "EIRLO_UPDATE_FROM=\($0.installed) EIRLO_UPDATE_TO=\($0.bundled) " } ?? ""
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
        /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin SUDO_UID=\(user) \(environment)/bin/bash "$script" "$app"
        """
    }
}
