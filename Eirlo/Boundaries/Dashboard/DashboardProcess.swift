import AppKit
import Observation
import OSLog

/// Starts one window process on demand and keeps its display state current.
@MainActor
final class DashboardProcess {
    private let controller: DashboardController
    private let settings: ApplicationSettingsController
    private var session: Session?

    init(controller: DashboardController, settings: ApplicationSettingsController) {
        self.controller = controller
        self.settings = settings
    }

    @discardableResult
    func show(_ window: DashboardWindow) -> Bool {
        if let session, session.channel?.isClosed != true {
            request(window, in: session)
            return true
        }
        stop()
        do {
            let app = Bundle.main.bundleURL
                .appendingPathComponent("Contents/Helpers/EirloDashboard.app", isDirectory: true)
            guard let bundle = Bundle(url: app), bundle.executableURL != nil,
                  let bundleID = bundle.bundleIdentifier else { throw CocoaError(.fileNoSuchFile) }
            NSApplication.shared.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
            let session = Session(listener: try DashboardListener())
            self.session = session
            request(window, in: session)

            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.arguments = ["--dashboard-endpoint", session.listener.path, String(getpid())]
            // The dashboard has its own bundle ID; use the menu process's active
            // language even if a different one is queued for the next launch.
            if let language = Bundle.main.preferredLocalizations.first {
                configuration.arguments += ["-AppleLanguages", "(\(language))"]
            }
            if CommandLine.arguments.contains("--uitesting") {
                configuration.arguments.append("--uitesting")
            }
            session.launch = Task { [weak self, weak session] in
                guard let session else { return }
                do {
                    let app = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                    guard let self, self.session === session else { app.terminate(); return }
                    session.application = app
                    session.listener.accept(from: app.processIdentifier) { [weak self, weak session] channel in
                        guard let self, let session, self.session === session else { channel.close(); return }
                        self.connected(channel, in: session)
                    }
                } catch {
                    self?.failedToLaunch(session, error: error)
                }
            }
            session.timeout = Task { [weak self, weak session] in
                do { try await Task.sleep(for: .seconds(8)) }
                catch { return }
                guard let self, let session else { return }
                self.failedToLaunch(session, error: POSIXError(.ETIMEDOUT))
            }
            return true
        } catch {
            AppLog.lifecycle.error("Could not launch the dashboard: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func connected(_ channel: DashboardChannel, in session: Session) {
        session.timeout?.cancel()
        session.channel = channel
        channel.onMessage = { [weak self, weak session] data in
            guard let self, let session else { return }
            self.handle(try JSONDecoder().decode(DashboardRequest.self, from: data), from: session)
        }
        channel.onClose = { [weak self, weak session] in
            Task { @MainActor in
                guard let self, let session, self.session === session else { return }
                let reopen = session.hasPresented ? Array(session.pendingWindows.keys) : []
                self.stop()
                for window in reopen { self.show(window) }
            }
        }
        channel.start()
        observe(session)
        channel.send(DashboardMessage.preferences(DashboardPreferenceChange.current(in: AppPreferences.store)))
        for (window, id) in session.pendingWindows {
            channel.send(presentation(window, id: id))
        }
    }

    private func failedToLaunch(_ session: Session, error: any Error) {
        guard self.session === session else { return }
        AppLog.lifecycle.error("Could not connect the dashboard: \(error.localizedDescription, privacy: .public)")
        stop()
    }

    private func request(_ window: DashboardWindow, in session: Session) {
        let id = UUID()
        session.pendingWindows[window] = id
        if let application = session.application {
            NSApplication.shared.yieldActivation(to: application)
        }
        session.channel?.send(presentation(window, id: id))
    }

    var needsQuickStart: Bool {
        !AppPreferences.store.bool(forKey: AppPreferenceKey.hasCompletedQuickStart)
            || (controller.telemetry.hasFans && !controller.controlAccess.isEnabled)
    }

    private func presentation(_ window: DashboardWindow, id: UUID) -> DashboardMessage {
        .show(window, requestID: id, showQuickStart: window == .overview && needsQuickStart)
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        session.launch?.cancel()
        session.timeout?.cancel()
        session.listener.close()
        for id in session.telemetryIDs { controller.interfaceDidDisappear(session.key(for: id)) }
        session.channel?.close()
        Task { [weak controller] in
            guard let controller, !controller.isInterfaceVisible else { return }
            await controller.releaseUIResources()
            AppLifecycleDelegate.relieveAllocatorPressure()
        }
    }

    private func observe(_ session: Session) {
        guard self.session === session else { return }
        let state = withObservationTracking {
            (DashboardWindowState(controller: controller), DashboardSettingsState(controller: settings))
        } onChange: { [weak self, weak session] in
            Task { @MainActor in
                guard let self, let session else { return }
                self.observe(session)
            }
        }
        send(state, to: session)
    }

    private func send(_ state: (DashboardWindowState, DashboardSettingsState), to session: Session) {
        guard self.session === session else { return }
        if state.0 != session.lastState {
            session.lastState = state.0
            session.channel?.send(DashboardMessage.state(state.0))
        }
        if state.1 != session.lastSettings {
            session.lastSettings = state.1
            session.channel?.send(DashboardMessage.settings(state.1))
        }
    }

    private func handle(_ request: DashboardRequest, from session: Session) {
        guard self.session === session else { return }
        if case .presented(let id) = request.action {
            session.hasPresented = true
            session.pendingWindows = session.pendingWindows.filter { $0.value != id }
            return
        }
        if case .telemetry(let id, let demand) = request.action {
            guard id.utf8.count <= 100 else { return }
            if demand == .none || demand == .temperatures([]) {
                session.telemetryIDs.remove(id)
                controller.interfaceDidDisappear(session.key(for: id))
            } else if session.telemetryIDs.count < 16 || session.telemetryIDs.contains(id) {
                session.telemetryIDs.insert(id)
                controller.interfaceDidAppear(session.key(for: id), demand: demand)
            }
            return
        }
        if case .preference(let change) = request.action {
            change.apply(to: AppPreferences.store)
            return
        }

        // Requests already accepted here remain owned by the menu bar process.
        Task { [weak self, weak session] in
            guard let self, let session, self.session === session, !controller.isTerminating else { return }
            let result = await perform(request.action)
            guard self.session === session, let id = request.id else { return }
            send((DashboardWindowState(controller: controller), DashboardSettingsState(controller: settings)), to: session)
            session.channel?.send(DashboardMessage.reply(id, result))
        }
    }

    private func perform(_ action: DashboardAction) async -> DashboardResult {
        switch action {
        case .refresh:
            await controller.refresh()
        case .refreshControlAccess:
            if controller.controlAccess == .requiresApproval,
               FileManager.default.fileExists(atPath: eirloLocalHelperPlistPath) {
                await controller.installBackgroundService()
            } else {
                controller.refreshControlAccess()
            }
        case .enableControl:
            await controller.requestControlAccess()
        case .preset(let id, let fanID):
            if let fanID { await controller.requestPreset(id, for: fanID)?.value }
            else { await controller.applyPresetAndRefresh(id) }
        case .personalised:
            await controller.applyPersonalisedAndRefresh()
        case .fixedRPM(let rpm, let fanID):
            if let fanID { await controller.requestFixedRPM(rpm, for: fanID)?.value }
            else { await controller.requestFixedRPMForAllFans(rpm)?.value }
        case .mode(let mode, let fanID):
            await controller.setMode(mode, for: fanID)
        case .beginPersonalisedAdjustment:
            controller.beginPersonalisedAdjustment()
        case .curves(let curves):
            await controller.updateCurves(curves)
        case .saveCurrentPreset(let name):
            return .preset(controller.saveCurrentAsPreset(named: name))
        case .saveCurvePreset(let name, let curves, let id):
            return .saved(controller.saveCurvePreset(named: name, curves: curves, replacing: id))
        case .deletePreset(let id):
            if let preset = controller.presets.first(where: { $0.id == id }) {
                controller.deletePreset(preset)
            }
        case .refreshLogin:
            settings.refreshLaunchAtLoginStatus()
        case .language(let language):
            settings.setLanguage(language)
        case .launchAtLogin(let enabled):
            settings.setLaunchesAtLogin(enabled)
        case .checkForUpdates:
            settings.checkForUpdates()
        case .completedQuickStart:
            if !controller.telemetry.hasFans || controller.controlAccess.isEnabled {
                AppPreferences.store.set(true, forKey: AppPreferenceKey.hasCompletedQuickStart)
            }
        case .quit:
            NSApplication.shared.terminate(nil)
        case .telemetry, .preference, .presented:
            break
        }
        return .done
    }

    @MainActor
    private final class Session {
        let listener: DashboardListener
        var application: NSRunningApplication?
        var channel: DashboardChannel?
        var launch: Task<Void, Never>?
        var timeout: Task<Void, Never>?
        let prefix = UUID().uuidString
        var telemetryIDs = Set<String>()
        var hasPresented = false
        var pendingWindows: [DashboardWindow: UUID] = [:]
        var lastState: DashboardWindowState?
        var lastSettings: DashboardSettingsState?

        init(listener: DashboardListener) {
            self.listener = listener
        }

        func key(for id: String) -> String { "\(prefix).\(id)" }
    }
}
