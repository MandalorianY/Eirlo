import Foundation
import ServiceManagement

let arguments = CommandLine.arguments
if arguments.dropFirst().first == "--local-helper-approval" {
    let opensSettings = arguments.count == 3 && arguments[2] == "--open-settings"
    guard arguments.count == 2 || opensSettings else { exit(EX_USAGE) }
    let status = SMAppService.statusForLegacyPlist(at: URL(fileURLWithPath: eirloLocalHelperPlistPath))
    if status == .requiresApproval && opensSettings {
        SMAppService.openSystemSettingsLoginItems()
    }
    let description = switch status {
    case .enabled: "enabled"
    case .requiresApproval: "requires-approval"
    case .notRegistered, .notFound: "unregistered"
    @unknown default: "unknown"
    }
    print(description)
    exit(EXIT_SUCCESS)
}

ProcessInfo.processInfo.processName = "Eirlo Fan Helper"
if arguments.count == 1 {
    // Ad hoc helpers require the explicit, user-bound local installation path.
    guard let requirement = ClientIdentityValidator.requirement else { exit(EX_NOPERM) }
    EirloFanControlService(
        requirement: requirement,
        localUserID: nil
    ).run()
}

guard (4...5).contains(arguments.count),
      let userID = uid_t(arguments[2]), userID != 0,
      let localRequirement = ClientIdentityValidator.localRequirement(
          cdhash: arguments[3],
          debugCertificate: arguments.count == 5 ? arguments[4] : nil
      )
else {
    exit(EX_USAGE)
}

let requirement: String
switch arguments[1] {
case "--local-client":
    requirement = localRequirement
case "--community-client" where arguments.count == 4:
    requirement = ClientIdentityValidator.communityRequirement
default:
    exit(EX_USAGE)
}

EirloFanControlService(
    requirement: requirement,
    localUserID: userID,
    maintenanceMarker: URL(fileURLWithPath: "/var/run/\(eirloHelperBundleID).install")
).run()
