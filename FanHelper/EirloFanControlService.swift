import Foundation
import OSLog
import SMCFanKit
import SMCKit

let helperLog = Logger(subsystem: ClientIdentityValidator.appBundleIdentifier, category: "FanHelper")

final class EirloFanControlService: NSObject, NSXPCListenerDelegate,
    EirloFanHelperProtocol, @unchecked Sendable {
    private let listener: NSXPCListener
    private let localUserID: uid_t?
    private let operationLock = NSLock()
    private let recoveryJournal: FanRecoveryJournal
    private let maintenanceMarker: URL?
    private let hardwareFactory: @Sendable () throws -> any HelperFanHardware
    private let processWatchdogFactory: @Sendable (@escaping @Sendable () -> Bool) throws -> HelperProcessWatchdog
    private var processWatchdog: HelperProcessWatchdog?
    private var controller: (any HelperFanHardware)?
    private var watchdog = FanControlWatchdog()
    private var watchdogTask: Task<Void, Never>?
    private var watchdogGeneration = 0
    private var restorationRetryDelay = FanControlTiming.watchdogRetryDelay
    private var activeConnectionIDs: Set<ObjectIdentifier> = []
    private var fanCount: Int?
    private var fanDescriptors: [Int: HelperFanHardwareDescriptor] = [:]
    private var targetWriteCadence = FanTargetWriteCadence()
    private var idleExitGeneration = 0
    private let watchdogTimeout = FanControlTiming.watchdogTimeout

    init(
        requirement: String,
        localUserID: uid_t?,
        listener: NSXPCListener = NSXPCListener(machServiceName: eirloHelperBundleID),
        recoveryJournal: FanRecoveryJournal = FanRecoveryJournal(url: FanRecoveryJournal.systemURL),
        maintenanceMarker: URL? = nil,
        hardwareFactory: @escaping @Sendable () throws -> any HelperFanHardware = { try SMCFanHardware() },
        processWatchdogFactory: @escaping @Sendable (@escaping @Sendable () -> Bool) throws -> HelperProcessWatchdog = {
            try HelperProcessWatchdog.start(isResponsive: $0)
        }
    ) {
        self.listener = listener
        self.recoveryJournal = recoveryJournal
        self.maintenanceMarker = maintenanceMarker
        self.hardwareFactory = hardwareFactory
        self.processWatchdogFactory = processWatchdogFactory
        self.localUserID = localUserID
        super.init()
        listener.delegate = self
        listener.setConnectionCodeSigningRequirement(requirement)
    }

    func run() -> Never {
        do {
            try operationLock.withLock {
                let pendingFans = try recoveryJournal.load()
                for index in pendingFans {
                    watchdog.recordManualControl(for: index, at: -.infinity)
                }
                restoreFansLocked(watchdog.activeFanIndices, reason: "Startup recovery")
                scheduleIdleExitLocked()
            }
        } catch {
            helperLog.fault("Could not start helper recovery: \(error.localizedDescription)")
            exit(EXIT_FAILURE)
        }
        listener.resume()
        RunLoop.current.run()
        fatalError("The helper run loop stopped unexpectedly")
    }

    func listener(
        _ listener: NSXPCListener,
        shouldAcceptNewConnection connection: NSXPCConnection
    ) -> Bool {
        if let localUserID, connection.effectiveUserIdentifier != localUserID { return false }
        let connectionID = ObjectIdentifier(connection)
        operationLock.lock()
        activeConnectionIDs.insert(connectionID)
        idleExitGeneration &+= 1
        operationLock.unlock()
        connection.exportedInterface = NSXPCInterface(with: EirloFanHelperProtocol.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in
            self?.connectionInvalidated(connectionID)
        }
        connection.resume()
        return true
    }

    func ping(reply: @escaping @Sendable (Bool, String?) -> Void) {
        reply(true, nil)
    }

    func setFanRPM(
        _ index: Int,
        rpm: Double,
        reply: @escaping @Sendable (Bool, String?) -> Void
    ) {
        operationLock.lock()
        var manualController: (any HelperFanHardware)?
        defer {
            if manualController != nil { scheduleWatchdogLocked() }
            finishProcessWatchdogOperationLocked()
            operationLock.unlock()
        }
        guard watchdog.staleFanIndices(timeout: watchdogTimeout).isEmpty else {
            reply(false, "System fan control recovery is pending.")
            return
        }
        if let maintenanceMarker, FileManager.default.fileExists(atPath: maintenanceMarker.path) {
            reply(false, "Fan helper maintenance is in progress.")
            return
        }
        do {
            let controller = try connectedController()
            try validate(index: index, controller: controller)
            let descriptor = try fanDescriptor(index: index, controller: controller)
            let target = try FanCommandPolicy.targetRPM(
                requested: rpm,
                minimum: descriptor.minimumRPM,
                maximum: descriptor.maximumRPM
            )
            // Record the fan before touching SMC so a restarted helper can release it.
            let activeFans = watchdog.activeFanIndices
            if !activeFans.contains(index) {
                try startProcessWatchdogLocked()
                try recoveryJournal.save(activeFans + [index])
            }
            watchdog.recordManualControl(for: index)
            manualController = controller
            try restoreOtherExpiredFans(index: index, controller: controller)
            let didEnterManualMode = try controller.acquireManualControl(index: index) {
                try self.restoreOtherExpiredFans(index: index, controller: controller)
            }
            let shouldWriteTarget = targetWriteCadence.shouldWrite(
                fanIndex: index,
                targetRPM: target,
                didEnterManualMode: didEnterManualMode
            )
            if shouldWriteTarget {
                try writeTarget(
                    target,
                    index: index,
                    dataSize: descriptor.targetDataSize,
                    controller: controller
                )
                targetWriteCadence.recordWrite(fanIndex: index, targetRPM: target)
                helperLog.debug("Fan \(index) target set to \(Int(target)) RPM")
            }
            // Acquisition can outlast a normal heartbeat period. Start the
            // acknowledged-control deadline after the transition completes.
            watchdog.recordManualControl(for: index)
            reply(true, nil)
        } catch {
            helperLog.error("Set RPM failed: \(error.localizedDescription)")
            if let manualController {
                do {
                    try restoreAutomatic(index: index, controller: manualController)
                } catch {
                    helperLog.fault("Manual control cleanup failed for fan \(index): \(error.localizedDescription)")
                }
            }
            resetControllerLocked()
            reply(false, helperFailureMessage(for: error))
        }
    }

    func setFanAutomatic(
        _ index: Int,
        reply: @escaping @Sendable (Bool, String?) -> Void
    ) {
        operationLock.lock()
        watchdog.requireSystemControl(for: index)
        let fallbackDeadline = watchdog.activeFanIndices.contains(index) ? armRecoveryDeadlineLocked() : nil
        defer {
            fallbackDeadline?.cancel()
            scheduleWatchdogLocked()
            operationLock.unlock()
        }
        do {
            let controller = try connectedController()
            try validate(index: index, controller: controller)
            try restoreAutomatic(index: index, controller: controller)
            reply(true, nil)
        } catch {
            helperLog.error("Restore System failed: \(error.localizedDescription)")
            resetControllerLocked()
            reply(false, error.localizedDescription)
        }
    }

    private func connectedController() throws -> any HelperFanHardware {
        if let controller { return controller }
        let newController = try hardwareFactory()
        controller = newController
        return newController
    }

    private func validate(index: Int, controller: any HelperFanHardware) throws {
        let count: Int
        if let fanCount {
            count = fanCount
        } else {
            let (bytes, _) = try controller.readKey(SMCFanKey.count)
            count = Int(bytes.first ?? 0)
            fanCount = count
        }
        try FanCommandPolicy.validate(index: index, fanCount: count)
    }

    private func fanDescriptor(
        index: Int,
        controller: any HelperFanHardware
    ) throws -> HelperFanHardwareDescriptor {
        if let cached = fanDescriptors[index] { return cached }
        let minimum = try fanValue(index: index, key: SMCFanKey.minimum, controller: controller)
        let maximum = try fanValue(index: index, key: SMCFanKey.maximum, controller: controller)
        let (_, targetDataSize) = try controller.readKey(SMCFanKey.key(SMCFanKey.target, fan: index))
        let descriptor = HelperFanHardwareDescriptor(
            minimumRPM: minimum,
            maximumRPM: maximum,
            targetDataSize: targetDataSize
        )
        fanDescriptors[index] = descriptor
        return descriptor
    }

    private func fanValue(index: Int, key: String, controller: any HelperFanHardware) throws -> Float {
        let (bytes, size) = try controller.readKey(SMCFanKey.key(key, fan: index))
        return SMCDataFormat.float(from: bytes, size: size)
    }

    private func restoreOtherExpiredFans(index: Int, controller: any HelperFanHardware) throws {
        // The operation lock keeps SMC writes serial, so service other fans between retries.
        for stale in watchdog.staleFanIndices(timeout: watchdogTimeout) where stale != index {
            try restoreAutomatic(index: stale, controller: controller)
        }
    }

    private func writeTarget(
        _ rpm: Float,
        index: Int,
        dataSize: UInt32,
        controller: any HelperFanHardware
    ) throws {
        let key = SMCFanKey.key(SMCFanKey.target, fan: index)
        let bytes = SMCDataFormat.bytes(from: rpm, size: dataSize)
        do {
            try controller.writeKey(key, bytes: bytes)
        } catch {
            let applied = try fanValue(index: index, key: SMCFanKey.target, controller: controller)
            guard abs(applied - rpm) <= 50 else { throw error }
        }
    }

    private func restoreAutomatic(index: Int, controller: any HelperFanHardware) throws {
        watchdog.requireSystemControl(for: index)
        defer { finishProcessWatchdogOperationLocked() }
        let modeKey = SMCFanKey.key(controller.modeKeyFormat, fan: index)
        let isLastManualFan = watchdog.activeFanIndices.allSatisfy { $0 == index }
        let releaseUnlock: (() throws -> Void)? = isLastManualFan && controller.ftstAvailable
            ? {
                do { try controller.resetFanControl() }
                catch {
                    let reset = (try? controller.readKey(SMCFanKey.forceTest))?.0.first
                    guard reset == 0 else { throw error }
                }
            } : nil
        try FanModeHandoff.release(
            writeAutomatic: { try controller.writeKey(modeKey, bytes: [0]) },
            clearTarget: {
                // Once the last Ftst override is released, macOS owns the target.
                guard releaseUnlock == nil,
                      let descriptor = try? self.fanDescriptor(index: index, controller: controller)
                else { return }
                try? self.writeTarget(0, index: index, dataSize: descriptor.targetDataSize, controller: controller)
            },
            releaseUnlock: releaseUnlock,
            readMode: { (try? controller.readKey(modeKey))?.0.first }
        )
        targetWriteCadence.clear(fanIndex: index)
        let activeFans = watchdog.activeFanIndices
        if activeFans.contains(index) {
            try recoveryJournal.save(activeFans.filter { $0 != index })
        }
        watchdog.recordAutomaticControl(for: index)
    }

    private func restoreStaleFans(generation: Int) {
        operationLock.lock()
        defer { operationLock.unlock() }
        guard generation == watchdogGeneration else { return }
        restoreFansLocked(watchdog.staleFanIndices(timeout: watchdogTimeout), reason: "Watchdog")
        scheduleIdleExitLocked()
    }

    private func connectionInvalidated(_ connectionID: ObjectIdentifier) {
        operationLock.lock()
        activeConnectionIDs.remove(connectionID)
        if FanServiceConnectionPolicy.shouldRestoreSystem(remainingConnectionCount: activeConnectionIDs.count) {
            restoreFansLocked(watchdog.activeFanIndices, reason: "Connection loss")
        }
        scheduleIdleExitLocked()
        operationLock.unlock()
    }

    private func scheduleIdleExitLocked() {
        guard activeConnectionIDs.isEmpty, watchdog.activeFanIndices.isEmpty else { return }
        idleExitGeneration &+= 1
        let exitGeneration = idleExitGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) { [weak self] in
            self?.terminateIfIdle(generation: exitGeneration)
        }
    }

    private func restoreFansLocked(_ indices: [Int], reason: String) {
        guard !indices.isEmpty else {
            scheduleWatchdogLocked()
            return
        }
        let fallbackDeadline = armRecoveryDeadlineLocked()
        defer { fallbackDeadline?.cancel() }
        var failed = false
        for index in indices {
            watchdog.requireSystemControl(for: index)
            do {
                let controller = try connectedController()
                try validate(index: index, controller: controller)
                try restoreAutomatic(index: index, controller: controller)
                helperLog.notice("\(reason) restored fan \(index) to System control")
            } catch {
                failed = true
                helperLog.fault("\(reason) failed to restore fan \(index): \(error.localizedDescription)")
                resetControllerLocked()
            }
        }
        scheduleWatchdogLocked()
        restorationRetryDelay = failed ? min(restorationRetryDelay * 2, 15) : FanControlTiming.watchdogRetryDelay
    }

    private func armRecoveryDeadlineLocked() -> DispatchWorkItem? {
        do {
            try startProcessWatchdogLocked()
            return nil
        } catch {
            helperLog.fault("Recovering System control without independent watchdog: \(error.localizedDescription)")
            return HelperProcessWatchdog.armRecoveryFallback()
        }
    }

    private func resetControllerLocked() {
        controller = nil
        fanCount = nil
        fanDescriptors.removeAll(keepingCapacity: true)
        targetWriteCadence.clearAll()
    }

    private func startProcessWatchdogLocked() throws {
        guard processWatchdog == nil else { return }
        processWatchdog = try processWatchdogFactory { [weak self] in
            guard let self, operationLock.try() else { return false }
            operationLock.unlock()
            return true
        }
    }

    private func finishProcessWatchdogOperationLocked() {
        guard let processWatchdog else { return }
        if watchdog.activeFanIndices.isEmpty {
            processWatchdog.stop()
            self.processWatchdog = nil
        } else {
            processWatchdog.recordProgress()
        }
    }

    private func scheduleWatchdogLocked() {
        watchdogTask?.cancel()
        watchdogTask = nil
        watchdogGeneration &+= 1
        let generation = watchdogGeneration
        guard let delay = watchdog.nextExpirationDelay(timeout: watchdogTimeout) else { return }
        let wait = FanControlTiming.watchdogScheduleDelay(after: delay, retryDelay: restorationRetryDelay)
        watchdogTask = Task.detached { [weak self] in
            do { try await Task.sleep(for: .seconds(wait), clock: .continuous) }
            catch { return }
            self?.restoreStaleFans(generation: generation)
        }
    }

    private func terminateIfIdle(generation: Int) {
        operationLock.lock()
        defer { operationLock.unlock() }
        guard generation == idleExitGeneration,
              activeConnectionIDs.isEmpty,
              watchdog.activeFanIndices.isEmpty else { return }
        exit(EXIT_SUCCESS)
    }
}
