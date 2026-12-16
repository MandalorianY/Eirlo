import Security
import XCTest

final class ClientIdentityValidatorTests: XCTestCase {
    func testSignedClientsRequireTheHelpersTeamAndTheAppIdentity() throws {
        for teamID in ["ABCDEFGHIJ", "0123456789"] {
            let requirement = try XCTUnwrap(ClientIdentityValidator.signedRequirement(teamID: teamID))
            XCTAssertEqual(requirement, """
                anchor apple generic and identifier "io.pelagia.eirlo" \
                and certificate leaf[subject.OU] = "\(teamID)"
                """)
            assertValidRequirement(requirement)
        }
    }

    func testMissingOrMalformedTeamCannotAuthorizeClients() {
        for teamID in [nil, "", "SHORT", "ABCDEFGHIJK", "abcdefghij", "ABCDE\" or "] {
            XCTAssertNil(ClientIdentityValidator.signedRequirement(teamID: teamID))
        }
    }

    func testLocalClientRemainsPinnedToItsHashAndOptionalDevelopmentCertificate() throws {
        let appHash = String(repeating: "a", count: 40)
        let certificateHash = String(repeating: "b", count: 40)
        let local = try XCTUnwrap(ClientIdentityValidator.localRequirement(cdhash: appHash))
        XCTAssertEqual(local, "cdhash H\"\(appHash)\"")
        assertValidRequirement(local)

        let debug = try XCTUnwrap(ClientIdentityValidator.localRequirement(
            cdhash: appHash, debugCertificate: certificateHash
        ))
        XCTAssertEqual(debug, """
            \(local) or (anchor apple generic and identifier "io.pelagia.eirlo" \
            and certificate leaf = H"\(certificateHash)")
            """)
        assertValidRequirement(debug)

        XCTAssertNil(ClientIdentityValidator.localRequirement(cdhash: "invalid"))
        XCTAssertNil(ClientIdentityValidator.localRequirement(cdhash: appHash, debugCertificate: "invalid"))
    }

    func testCommunityUpdatesRequirePinnedSignerAndEirloIdentifier() throws {
        let requirement = ClientIdentityValidator.communityRequirement
        XCTAssertEqual(requirement, """
            identifier "io.pelagia.eirlo" and certificate leaf = H"a15bdcff6e09d0f7ccf5b1415f1774f7fdf146a0"
            """)
        assertValidRequirement(requirement)
        var parsed: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(requirement as CFString, [], &parsed), errSecSuccess)
        var code: SecCode?
        XCTAssertEqual(SecCodeCopySelf([], &code), errSecSuccess)
        XCTAssertNotEqual(SecCodeCheckValidity(try XCTUnwrap(code), [], try XCTUnwrap(parsed)), errSecSuccess)
    }

    func testExecutablePreflightRequiresExactCodeDirectoryHash() throws {
        let url = try XCTUnwrap(Bundle.main.executableURL)
        var code: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(url as CFURL, [], &code), errSecSuccess)
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        XCTAssertEqual(SecCodeCopySigningInformation(try XCTUnwrap(code), flags, &info), errSecSuccess)
        let fields = try XCTUnwrap(info as? [String: Any])
        let hash = try XCTUnwrap(fields[kSecCodeInfoUnique as String] as? Data)
            .map { String(format: "%02x", $0) }.joined()

        XCTAssertTrue(ClientIdentityValidator.matchesExecutable(url, cdhash: hash))
        XCTAssertFalse(ClientIdentityValidator.matchesExecutable(url, cdhash: String(repeating: "0", count: 40)))
        XCTAssertFalse(ClientIdentityValidator.matchesExecutable(url, cdhash: "invalid"))
        XCTAssertFalse(ClientIdentityValidator.matchesExecutable(url.appendingPathComponent("missing"), cdhash: hash))
    }

    private func assertValidRequirement(
        _ text: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        var requirement: SecRequirement?
        XCTAssertEqual(
            SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess,
            file: file, line: line
        )
        XCTAssertNotNil(requirement, file: file, line: line)
    }
}
