import Foundation
import Security

enum ClientIdentityValidator {
    static let appBundleIdentifier = "io.pelagia.eirlo"

    // The operator approves this publisher once. Never take a signer from the calling app.
    static let communityRequirement = """
        identifier "io.pelagia.eirlo" and certificate leaf = H"a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0"
        """

    static var requirement: String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(
                  staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information
              ) == errSecSuccess,
              let information = information as? [String: Any]
        else { return nil }
        return signedRequirement(teamID: information[kSecCodeInfoTeamIdentifier as String] as? String)
    }

    static func signedRequirement(teamID: String?) -> String? {
        guard let teamID, teamID.utf8.count == 10,
              teamID.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) })
        else { return nil }
        return """
            anchor apple generic and identifier "\(appBundleIdentifier)" \
            and certificate leaf[subject.OU] = "\(teamID)"
            """
    }

    static func localRequirement(cdhash: String, debugCertificate: String? = nil) -> String? {
        guard isHash(cdhash) else { return nil }
        let app = "cdhash H\"\(cdhash)\""
        guard let debugCertificate else { return app }
        guard isHash(debugCertificate) else { return nil }
        return """
            \(app) or (anchor apple generic and identifier "\(appBundleIdentifier)" \
            and certificate leaf = H"\(debugCertificate)")
            """
    }

    static func matchesExecutable(_ url: URL, cdhash: String) -> Bool {
        guard let text = localRequirement(cdhash: cdhash) else { return false }
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code
        else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static func isHash(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
}
