import Foundation

@MainActor
enum AppComposition {
    static let controller: DashboardController = {
        #if DEBUG
        let gateway: any HardwareGateway
        let repository: any PresetRepository
        if CommandLine.arguments.contains("--uitesting") {
            let controlAccess: HardwareControlAccess
            if CommandLine.arguments.contains("--uitesting-local-helper-unavailable") {
                controlAccess = .localHelperUnavailable
            } else if CommandLine.arguments.contains("--uitesting-control-setup") {
                controlAccess = .notRegistered
            } else {
                controlAccess = .enabled
            }
            let slowManualHandoff = CommandLine.arguments.contains("--uitesting-slow-fan-handoff")
            gateway = SimulatedHardwareGateway(
                hasTwoFans: CommandLine.arguments.contains("--uitesting-two-fans"),
                automaticFansAreStopped: CommandLine.arguments.contains("--uitesting-stopped-fan"),
                controlAccess: controlAccess,
                backgroundServiceStartupDelay: CommandLine.arguments.contains("--uitesting-slow-helper")
                    ? .seconds(8) : .zero,
                // XCTest waits for the native menu to settle after sending pointer events.
                manualControlDelay: slowManualHandoff ? .seconds(18) : .zero
            )
            let simulatedRepository = InMemoryPresetRepository()
            if slowManualHandoff {
                simulatedRepository.saveControlSelection(.personalised([
                    FanProfile(fanID: "fan-0", mode: .fixed, fixedRPM: 3_300, curve: .balanced)
                ]))
            }
            repository = simulatedRepository
        } else if ProcessInfo.processInfo.environment["EIRLO_USE_SIMULATION"] == "1" {
            gateway = SimulatedHardwareGateway()
            repository = UserDefaultsPresetRepository(defaults: AppPreferences.store)
        } else {
            gateway = SystemHardwareGateway()
            repository = UserDefaultsPresetRepository(defaults: AppPreferences.store)
        }
        #else
        let gateway: any HardwareGateway = SystemHardwareGateway()
        let repository: any PresetRepository = UserDefaultsPresetRepository(defaults: AppPreferences.store)
        #endif
        return DashboardController(gateway: gateway, repository: repository)
    }()
}
