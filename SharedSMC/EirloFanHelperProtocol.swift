import Foundation

let eirloHelperBundleID = "io.pelagia.eirlo.smcfanhelper"
let eirloLocalHelperPlistPath = "/Library/LaunchDaemons/\(eirloHelperBundleID).local.plist"
let eirloHelperPlistName = "io.pelagia.eirlo.smcfanhelper.plist"

enum EirloFanHelperFailureCode: String, Sendable {
    case manualModeTimedOut = "manual_mode_timed_out"

    static func message(for code: Self, detail: String) -> String {
        "\(code.rawValue)|\(detail)"
    }

    static func parse(_ message: String?) -> (code: Self, detail: String?)? {
        guard let message else { return nil }
        let components = message.split(separator: "|", maxSplits: 1).map(String.init)
        guard let rawCode = components.first, let code = Self(rawValue: rawCode) else {
            return nil
        }
        return (code, components.count > 1 ? components[1] : nil)
    }
}

@objc protocol EirloFanHelperProtocol {
    func ping(reply: @escaping @Sendable (Bool, String?) -> Void)

    func setFanRPM(
        _ index: Int,
        rpm: Double,
        reply: @escaping @Sendable (Bool, String?) -> Void
    )

    func setFanAutomatic(
        _ index: Int,
        reply: @escaping @Sendable (Bool, String?) -> Void
    )
}
