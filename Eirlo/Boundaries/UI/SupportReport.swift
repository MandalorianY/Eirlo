import Foundation

/// An allowlist, not a dump of controller state. Localize field names but keep codes stable
/// across languages so reports can be compared without sharing raw logs.
struct SupportReport: Identifiable {
    let id = UUID()
    let fanCount: Int
    let simulated: Bool
    let access: HardwareControlAccess
    let issue: DashboardIssue?

    private var accessCode: String {
        switch access {
        case .enabled: "enabled"
        case .notRegistered: "not_registered"
        case .requiresApproval: "requires_approval"
        case .unavailable: "unavailable"
        case .localHelperUnavailable: "local_helper_unavailable"
        }
    }

    var text: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let model = simulated ? String(localized: "simulation") : Self.modelIdentifier()
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let issueCode = issue?.diagnosticCode ?? String(localized: "none")
        return [
            "Eirlo: \(version) (\(build))",
            "macOS: \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            String(localized: "Model: \(model)"),
            String(localized: "Language: \(language)"),
            String(localized: "Fans: \(fanCount)"),
            String(localized: "Control access: \(accessCode)"),
            String(localized: "Issue: \(issueCode)")
        ].joined(separator: "\n")
    }

    private static func modelIdentifier() -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        var size = buffer.count
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return String(localized: "unknown") }
        return buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }
}
