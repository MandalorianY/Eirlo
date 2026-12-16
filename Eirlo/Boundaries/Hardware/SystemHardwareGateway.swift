import Foundation
import OSLog
import Security
import ServiceManagement

@MainActor
final class SystemHardwareGateway: HardwareGateway {
    let sourceDescription = "Apple SMC"
    private static let usesLocalInstaller: Bool = {
        if Bundle.main.object(forInfoDictionaryKey: "EirloCommunityBuild") as? Bool == true { return true }
        var code: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess,
              let code,
              SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let flags = (information as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32
        else { return false }
        return SecCodeSignatureFlags(rawValue: flags).contains(.adhoc)
    }()

    private var installingLocalHelper = false
    private var checkedUpdate = false
    private let helperService: SMAppService
    private let temperatureReader = SMCTemperatureReader()
    private let fanTelemetryReader = SMCFanTelemetryReader()
    private let writer: EirloFanXPCClient
    private let localHelperPlistPath: String?
    private let makeHelperProbe: () -> EirloFanXPCClient
    private let recoveryJournalURL: URL?
    private let commandGate = FanCommandGate()
    private var commandedModes: [String: FanModeKind] = [:]
    private var unconfirmedFanIDs: Set<String> = []
    private var commandCadence = FanCommandCadence()
    private(set) var controlAccess: HardwareControlAccess

    init(
        writer: EirloFanXPCClient = EirloFanXPCClient(),
        controlAccess: HardwareControlAccess? = nil,
        recoveryJournalURL: URL? = FanRecoveryJournal.systemURL,
        localHelperPlistPath: String? = eirloLocalHelperPlistPath,
        makeHelperProbe: @escaping () -> EirloFanXPCClient = { EirloFanXPCClient() }
    ) {
        let helperService = SMAppService.daemon(plistName: eirloHelperPlistName)
        self.helperService = helperService
        self.writer = writer
        self.localHelperPlistPath = localHelperPlistPath
        self.makeHelperProbe = makeHelperProbe
        self.recoveryJournalURL = recoveryJournalURL
        self.controlAccess = .unavailable
        self.controlAccess = controlAccess ?? registeredControlAccess()
        AppLog.hardware.notice(
            "Hardware gateway initialized controlAccess=\(String(describing: self.controlAccess), privacy: .public)"
        )
    }

    private var hasLocalHelper: Bool {
        localHelperPlistPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
    }

    private func registeredControlAccess() -> HardwareControlAccess {
        // The local installer bootstraps launchd directly. Verify that job over XPC.
        if hasLocalHelper { return .enabled }
        if Self.usesLocalInstaller { return .localHelperUnavailable }
        return switch helperService.status {
        case .enabled: .enabled
        case .notRegistered: .notRegistered
        case .requiresApproval: .requiresApproval
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }

    func readTemperatures(
        scope: TemperatureReadScope,
        recordHistory: Bool
    ) async throws -> TemperatureSnapshot {
        try await temperatureReader.readTemperatures(
            scope: scope,
            recordHistory: recordHistory
        )
    }

    func trimTemperatureHistory(keepingLast count: Int) async {
        await temperatureReader.trimHistories(keepingLast: count)
    }

    func readFanTelemetry() async throws -> FanTelemetrySnapshot {
        let telemetry = try await fanTelemetryReader.read(commandedModes: commandedModes)
        for fan in telemetry.fans {
            if commandedModes[fan.id] == nil { commandedModes[fan.id] = fan.mode }
            if fan.mode == .automatic { commandCadence.clear(fanID: fan.id) }
        }
        return telemetry
    }

    func setFan(id: String, command: FanCommand) async throws {
        try await commandGate.withLock {
            try await setFanSerially(id: id, command: command)
        }
    }

    private func setFanSerially(id: String, command: FanCommand) async throws {
        let index = try fanIndex(from: id)
        switch command {
        case .automatic:
            guard controlAccess.isEnabled else {
                guard !unconfirmedFanIDs.contains(id),
                      commandedModes[id] == nil || commandedModes[id] == .automatic else {
                    throw HardwareGatewayError.privilegedHelperRequired
                }
                AppLog.hardware.debug(
                    "System control already applies fan=\(id, privacy: .public) because helper access=\(String(describing: self.controlAccess), privacy: .public)"
                )
                commandedModes[id] = .automatic
                return
            }
            unconfirmedFanIDs.insert(id)
            do {
                try await writer.setFanAutomatic(index)
            } catch {
                throw HardwareGatewayError.fanControlFailed(error.localizedDescription)
            }
            commandCadence.clear(fanID: id)
            commandedModes[id] = .automatic
            unconfirmedFanIDs.remove(id)
            AppLog.hardware.notice("Restored System control fan=\(id, privacy: .public)")
            disconnectHelperIfIdle()
        case .fixed(let targetRPM), .curve(let targetRPM):
            let mode = command.mode
            guard controlAccess.isEnabled, !installingLocalHelper else {
                AppLog.hardware.warning(
                    "Rejected fan command fan=\(id, privacy: .public) mode=\(mode.rawValue, privacy: .public) controlAccess=\(String(describing: self.controlAccess), privacy: .public)"
                )
                throw controlAccess == .unavailable && hasLocalHelper
                    ? HardwareGatewayError.fanControlHelperUnavailable
                    : HardwareGatewayError.privilegedHelperRequired
            }
            guard commandCadence.shouldSend(fanID: id, mode: mode, targetRPM: targetRPM) else {
                commandedModes[id] = mode
                return
            }
            // A lost reply cannot tell us whether the helper applied the write.
            commandedModes[id] = mode
            unconfirmedFanIDs.insert(id)
            do {
                try await writer.setFanRPM(index, rpm: Double(targetRPM))
            } catch {
                commandCadence.clear(fanID: id)
                if let clientError = error as? FanControlClientError {
                    switch clientError {
                    case .helperUnavailable, .requestTimedOut:
                        controlAccess = .unavailable
                        writer.disconnect()
                        throw HardwareGatewayError.fanControlHelperUnavailable
                    case .manualModeTimedOut:
                        await restoreSystemControlAfterFailure(fanID: id, index: index)
                        throw HardwareGatewayError.fanControlTimedOut
                    case .commandFailed:
                        await restoreSystemControlAfterFailure(fanID: id, index: index)
                        throw HardwareGatewayError.fanControlFailed(error.localizedDescription)
                    }
                }
                await restoreSystemControlAfterFailure(fanID: id, index: index)
                throw HardwareGatewayError.fanControlFailed(error.localizedDescription)
            }
            commandCadence.record(fanID: id, mode: mode, targetRPM: targetRPM)
            commandedModes[id] = mode
            unconfirmedFanIDs.remove(id)
            AppLog.hardware.debug(
                "Applied fan command fan=\(id, privacy: .public) mode=\(mode.rawValue, privacy: .public) targetRPM=\(targetRPM)"
            )
        }
    }

    @discardableResult
    func restoreAutomaticControl() async -> Bool {
        await commandGate.withLock {
            await restoreAutomaticControlSerially()
        }
    }

    private func restoreAutomaticControlSerially() async -> Bool {
        defer { writer.disconnect() }
        let needsRestore = !unconfirmedFanIDs.isEmpty || commandedModes.values.contains { $0 != .automatic }
        // A failed probe blocks manual control, but a pending System restore can still retry.
        guard controlAccess.isEnabled || (hasLocalHelper && needsRestore) else {
            guard !needsRestore else { return false }
            return await isRecoveryJournalEmpty()
        }
        var restoredAllFans = true
        let fanIDs = Set(commandedModes.keys).union(unconfirmedFanIDs)
        for id in fanIDs {
            do {
                let index = try fanIndex(from: id)
                try await writer.setFanAutomatic(index)
                commandCadence.clear(fanID: id)
                commandedModes[id] = .automatic
                unconfirmedFanIDs.remove(id)
                AppLog.hardware.notice(
                    "Restored System control during bulk restore fan=\(id, privacy: .public)"
                )
            } catch {
                restoredAllFans = false
                let errorType = AppLog.errorType(error)
                AppLog.hardware.fault(
                    "Bulk System-control restore failed fan=\(id, privacy: .public) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
                )
            }
        }
        guard restoredAllFans, unconfirmedFanIDs.isEmpty else { return false }
        return await isRecoveryJournalEmpty()
    }

    private func isRecoveryJournalEmpty() async -> Bool {
        guard let recoveryJournalURL else { return true }
        return await Task.detached(priority: .utility) {
            let journal = FanRecoveryJournal(url: recoveryJournalURL)
            return (try? journal.load())?.isEmpty == true
        }.value
    }

    private func restoreSystemControlAfterFailure(fanID: String, index: Int) async {
        do {
            try await writer.setFanAutomatic(index)
            commandedModes[fanID] = .automatic
            unconfirmedFanIDs.remove(fanID)
            AppLog.hardware.warning(
                "Fan command failed; restored System control fan=\(fanID, privacy: .public)"
            )
        } catch {
            let errorType = AppLog.errorType(error)
            AppLog.hardware.fault(
                "Fan command failed and immediate System restore also failed fan=\(fanID, privacy: .public) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
        }
        disconnectHelperIfIdle()
    }

    func installBackgroundService() async throws {
        refreshControlAccess()
        if hasLocalHelper {
            guard !installingLocalHelper else { return }
            if !checkedUpdate && localHelperPlistPath == eirloLocalHelperPlistPath {
                checkedUpdate = true
                installingLocalHelper = true
                defer { installingLocalHelper = false }
                do {
                    if let update = try await LocalHelperInstaller.pendingUpdate(),
                       unconfirmedFanIDs.isEmpty, commandedModes.values.allSatisfy({ $0 == .automatic }),
                       await isRecoveryJournalEmpty(), !Task.isCancelled {
                        writer.disconnect()
                        try await LocalHelperInstaller.install(update: update)
                    }
                } catch {
                    // Cancellation or rollback can leave the previous compatible helper running.
                    AppLog.hardware.warning("Eirlo update deferred; verifying the installed helper")
                }
            }
            try await verifyLocalHelper()
            return
        }
        guard !Self.usesLocalInstaller else { return }
        switch helperService.status {
        case .notRegistered, .notFound:
            try helperService.register()
        case .enabled:
            // A crashed or restarting process does not invalidate its registration.
            // Removing it here can leave an approved helper unregistered if register fails.
            try await verifyBackgroundService()
            return
        case .requiresApproval:
            return
        @unknown default:
            throw HardwareGatewayError.privilegedHelperRequired
        }
        refreshControlAccess()
    }

    private func verifyBackgroundService() async throws {
        // Finishing the probe must not disconnect an in-flight System restore during sleep or quit.
        let probe = makeHelperProbe()
        defer { probe.disconnect() }
        try await probe.checkAvailability()
    }

    private func verifyLocalHelper() async throws {
        do {
            try await verifyBackgroundService()
            controlAccess = .enabled
        } catch let error as FanControlClientError {
            controlAccess = .unavailable
            AppLog.hardware.error("Local fan helper check failed: \(error.localizedDescription, privacy: .public)")
            throw HardwareGatewayError.fanControlHelperUnavailable
        }
    }

    func requestControlAccess() async throws {
        guard !installingLocalHelper else { throw HardwareGatewayError.privilegedHelperRequired }
        if Self.usesLocalInstaller && !hasLocalHelper {
            installingLocalHelper = true
            defer { installingLocalHelper = false }
            try await LocalHelperInstaller.install()
            guard hasLocalHelper else { throw HardwareGatewayError.privilegedHelperRequired }
        }
        if hasLocalHelper {
            if let localHelperPlistPath,
               SMAppService.statusForLegacyPlist(at: URL(fileURLWithPath: localHelperPlistPath)) == .requiresApproval {
                controlAccess = .requiresApproval
                SMAppService.openSystemSettingsLoginItems()
                throw HardwareGatewayError.helperApprovalRequired
            }
            do {
                try await verifyLocalHelper()
            } catch HardwareGatewayError.fanControlHelperUnavailable {
                SMAppService.openSystemSettingsLoginItems()
                throw HardwareGatewayError.fanControlHelperUnavailable
            }
            return
        }
        guard !Self.usesLocalInstaller else { return }
        refreshControlAccess()
        switch helperService.status {
        case .enabled:
            try await writer.checkAvailability()
            disconnectHelperIfIdle()
            return
        case .notRegistered, .notFound:
            try helperService.register()
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            throw HardwareGatewayError.helperApprovalRequired
        @unknown default:
            throw HardwareGatewayError.privilegedHelperRequired
        }
        refreshControlAccess()
        if helperService.status == .requiresApproval {
            controlAccess = .requiresApproval
            SMAppService.openSystemSettingsLoginItems()
            throw HardwareGatewayError.helperApprovalRequired
        }
    }

    func refreshControlAccess() {
        // The local plist can remain on disk when macOS has disabled the daemon.
        guard !installingLocalHelper, !(!controlAccess.isEnabled && hasLocalHelper) else { return }
        let newAccess = registeredControlAccess()
        if controlAccess != newAccess {
            AppLog.hardware.notice(
                "Control access changed previous=\(String(describing: self.controlAccess), privacy: .public) current=\(String(describing: newAccess), privacy: .public)"
            )
            controlAccess = newAccess
        }
    }

    private func disconnectHelperIfIdle() {
        guard !commandedModes.values.contains(where: { $0 != .automatic }) else { return }
        writer.disconnect()
    }

    private func fanIndex(from id: String) throws -> Int {
        guard id.hasPrefix("fan-"), let index = Int(id.dropFirst(4)) else {
            AppLog.hardware.error("Invalid fan identifier id=\(id, privacy: .public)")
            throw HardwareGatewayError.fanNotFound(id)
        }
        return index
    }
}

@MainActor
private final class FanCommandGate {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withLock<T>(_ operation: () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        if !isLocked {
            isLocked = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        guard !waiters.isEmpty else {
            isLocked = false
            return
        }
        waiters.removeFirst().resume()
    }
}
