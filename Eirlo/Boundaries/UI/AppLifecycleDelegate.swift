import AppKit
import Darwin
import OSLog
#if EIRLO_DASHBOARD_PROCESS
import SwiftUI
#endif

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var controller: DashboardController?
    private var applicationSettings: ApplicationSettingsController?
    private var isTerminating = false
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var thermalStateObserver: NSObjectProtocol?
    private var dashboardWindowController: NSWindowController?
    private var settingsWindowController: NSWindowController?
    private var addedDockIcon = false
    private var menuBarController: NativeMenuBarController?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var dashboardProcess: DashboardProcess?
    private var windowRemote: DashboardRemote?

    func configure(
        controller: DashboardController,
        applicationSettings: ApplicationSettingsController,
        windowRemote: DashboardRemote? = nil
    ) {
        self.controller = controller
        self.applicationSettings = applicationSettings
        self.windowRemote = windowRemote
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if EIRLO_DASHBOARD_PROCESS
        if let windowRemote { startWindowProcess(windowRemote) }
        #else
        guard let controller, let applicationSettings else {
            AppLog.lifecycle.fault("Launch failed because dependencies were not configured")
            assertionFailure("AppLifecycleDelegate must be configured before launch")
            return
        }
        dashboardProcess = DashboardProcess(controller: controller, settings: applicationSettings)
        let isUITesting = CommandLine.arguments.contains("--uitesting")
        let isMenuBarOnlyUITesting = CommandLine.arguments.contains("--uitesting-menu-bar-only")
        #if DEBUG
        if isUITesting && !CommandLine.arguments.contains("--uitesting-quick-start") {
            AppPreferences.store.set(true, forKey: AppPreferenceKey.hasCompletedQuickStart)
        }
        #endif
        if isUITesting {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        applicationSettings.observeUpdateSession { [weak self] in self?.updateDockPresence() }
        applicationSettings.startUpdateChecks()
        menuBarController = NativeMenuBarController(
            controller: controller,
            applicationSettings: applicationSettings,
            openDashboard: { [weak self] in self?.openDashboard(isUserInitiated: true) }
        )
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "unknown"
        let operatingSystem = ProcessInfo.processInfo.operatingSystemVersionString
        AppLog.lifecycle.notice(
            "Launch session=\(AppLog.sessionID, privacy: .public) version=\(version, privacy: .public) build=\(build, privacy: .public) os=\(operatingSystem, privacy: .public) source=\(controller.sourceDescription, privacy: .public)"
        )
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak controller] _ in
            Task { @MainActor in
                await controller?.prepareForSleep()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak controller] _ in
            Task { @MainActor in
                await controller?.resumeAfterWake(
                    thermalCondition: Self.thermalCondition(
                        for: ProcessInfo.processInfo.thermalState
                    )
                )
            }
        }
        thermalStateObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak controller] _ in
            Task { @MainActor in
                await controller?.handleSystemThermalCondition(
                    Self.thermalCondition(for: ProcessInfo.processInfo.thermalState)
                )
            }
        }
        startMemoryPressureMonitoring()
        Task { @MainActor [weak self, controller] in
            let initialThermalCondition = Self.thermalCondition(
                for: ProcessInfo.processInfo.thermalState
            )
            await controller.bootstrap(
                initialThermalCondition: initialThermalCondition
            ) { [weak self] in
                guard let self, !isTerminating else { return }
                menuBarController?.showTelemetry()
                AppLog.lifecycle.notice("Initial telemetry ready sensors=\(controller.telemetry.sensors.count)")
                let opensTestWindow = isUITesting && !CommandLine.arguments.contains("--uitesting-quick-start")
                let shouldOpen = dashboardProcess?.needsQuickStart == true || opensTestWindow
                if !isMenuBarOnlyUITesting && shouldOpen { openDashboard(isUserInitiated: true) }
                if controller.controlAccess.isEnabled {
                    await controller.installBackgroundService()
                    if !shouldOpen && !isMenuBarOnlyUITesting && dashboardProcess?.needsQuickStart == true {
                        openDashboard(isUserInitiated: true)
                    }
                }
            }
            await controller.handleSystemThermalCondition(
                Self.thermalCondition(for: ProcessInfo.processInfo.thermalState)
            )
            AppLog.lifecycle.notice(
                "Bootstrap finished sensors=\(controller.telemetry.sensors.count) fans=\(controller.telemetry.fans.count) controlAccess=\(String(describing: controller.controlAccess), privacy: .public)"
            )
            guard let self, !isTerminating else { return }
            menuBarController?.showTelemetry()
            menuBarController?.showPresets()
        }
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if let windowRemote {
            windowRemote.send(.refreshControlAccess)
        } else {
            controller?.refreshControlAccess()
        }
    }

    #if !EIRLO_DASHBOARD_PROCESS
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard(isUserInitiated: true)
        return false
    }
    #endif

    private func openDashboard(isUserInitiated: Bool = false, showQuickStart: Bool = false) {
        guard !isTerminating else { return }
        #if EIRLO_DASHBOARD_PROCESS
        guard let controller, let applicationSettings else { return }
        if let window = dashboardWindowController?.window {
            AppLog.lifecycle.debug("Bringing existing dashboard window forward")
            presentWindow(window, isUserInitiated: isUserInitiated)
            return
        }

        AppLog.lifecycle.notice("Opening dashboard window")
        let content = DashboardView(showQuickStart: showQuickStart)
            .environment(controller)
            .environment(applicationSettings)
            .defaultAppStorage(AppPreferences.store)
        let hostingController = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Eirlo"
        window.identifier = NSUserInterfaceItemIdentifier("dashboard")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.minSize = NSSize(
            width: DashboardView.minimumWidth,
            height: DashboardView.minimumHeight
        )
        window.setContentSize(NSSize(width: 1_080, height: 720))
        window.center()
        if AppPreferences.store === UserDefaults.standard {
            let frameName = "Eirlo.Dashboard"
            window.setFrameUsingName(frameName)
            window.setFrameAutosaveName(frameName)
        }
        window.delegate = self

        let windowController = NSWindowController(window: window)
        dashboardWindowController = windowController
        updateDockPresence()
        presentWindow(window, isUserInitiated: isUserInitiated)
        #else
        dashboardProcess?.show(.overview)
        #endif
    }

    @objc func openSettings() {
        guard !isTerminating else { return }
        #if EIRLO_DASHBOARD_PROCESS
        guard let controller, let applicationSettings else { return }
        if let window = settingsWindowController?.window {
            presentWindow(window, isUserInitiated: true)
            return
        }

        let content = TabView {
            Tab("General", systemImage: "gearshape") {
                SettingsScreen()
            }
            Tab("About", systemImage: "info.circle") {
                AboutScreen()
            }
        }
        .frame(width: 700, height: 540)
        .environment(controller)
        .environment(applicationSettings)
        .defaultAppStorage(AppPreferences.store)
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = String(localized: "Settings")
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 700, height: 540))
        window.center()
        window.delegate = self
        settingsWindowController = NSWindowController(window: window)
        updateDockPresence()
        presentWindow(window, isUserInitiated: true)
        #else
        dashboardProcess?.show(.settings)
        #endif
    }

    private func presentWindow(_ window: NSWindow, isUserInitiated: Bool) {
        let app = NSApplication.shared
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        app.activate()
        window.makeKeyAndOrderFront(nil)
        if isUserInitiated, !app.isActive {
            // Reveal the window even when macOS delays the activation request.
            window.orderFrontRegardless()
        }
    }

    #if EIRLO_DASHBOARD_PROCESS
    private func startWindowProcess(_ remote: DashboardRemote) {
        remote.onMessage = { [weak self] message in
            guard let self, !isTerminating else { return }
            switch message {
            case .state(let state):
                controller?.receiveWindowState(state)
            case .settings(let state):
                applicationSettings?.receiveWindowState(state)
            case .preferences(let changes):
                for change in changes { change.apply(to: AppPreferences.store) }
            case .show(let window, let id, let showQuickStart):
                switch window {
                case .overview: openDashboard(isUserInitiated: true, showQuickStart: showQuickStart)
                case .settings: openSettings()
                }
                windowRemote?.send(.presented(id))
            case .reply:
                break
            }
        }
        remote.onClose = { [weak self] in
            guard let self, !isTerminating else { return }
            // A modal guide must not keep the dashboard alive after its owner exits.
            for window in [dashboardWindowController?.window, settingsWindowController?.window] {
                if let sheet = window?.attachedSheet { window?.endSheet(sheet) }
            }
            NSApplication.shared.terminate(nil)
        }
        remote.start()
    }
    #endif

    @objc func quitEirlo() {
        if let windowRemote { windowRemote.send(.quit) }
        else { NSApplication.shared.terminate(nil) }
    }

    private func quitWhenLastWindowCloses() {
        guard windowRemote != nil, !isTerminating else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !isTerminating,
                  dashboardWindowController == nil, settingsWindowController == nil else { return }
            NSApplication.shared.terminate(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsWindowController?.window {
            settingsWindowController?.contentViewController = nil
            settingsWindowController = nil
            updateDockPresence()
            quitWhenLastWindowCloses()
            return
        }
        guard window === dashboardWindowController?.window else { return }
        AppLog.lifecycle.notice("Closing dashboard window")
        dashboardWindowController?.contentViewController = nil
        dashboardWindowController = nil
        updateDockPresence()
        quitWhenLastWindowCloses()
    }

    private func updateDockPresence() {
        guard !isTerminating else { return }
        let app = NSApplication.shared
        #if EIRLO_DASHBOARD_PROCESS
        let isUpdating = false
        #else
        let isUpdating = applicationSettings?.isUpdateSessionInProgress == true
        #endif
        if dashboardWindowController != nil || settingsWindowController != nil || isUpdating {
            if app.activationPolicy() == .accessory, app.setActivationPolicy(.regular) {
                addedDockIcon = true
                #if !EIRLO_DASHBOARD_PROCESS
                // Sparkle's checking window only requests activation for accessory apps.
                if isUpdating { app.activate() }
                #endif
            }
        } else if addedDockIcon, app.setActivationPolicy(.accessory) {
            addedDockIcon = false
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        if windowRemote != nil {
            isTerminating = true
            return .terminateNow
        }
        guard let controller else { return .terminateNow }
        isTerminating = true
        AppLog.lifecycle.notice("Termination requested; restoring System fan control")
        Task { @MainActor in
            let confirmed = await controller.prepareForTermination()
            if confirmed { dashboardProcess?.stop() }
            isTerminating = confirmed
            sender.reply(toApplicationShouldTerminate: confirmed)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.lifecycle.notice("Application will terminate")
        windowRemote?.close()
        dashboardWindowController?.close()
        settingsWindowController?.close()
        menuBarController?.invalidate()
        menuBarController = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let thermalStateObserver {
            NotificationCenter.default.removeObserver(thermalStateObserver)
        }
    }

    private func startMemoryPressureMonitoring() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self else { return }
            let isCritical = source?.data.contains(.critical) == true
            Task { @MainActor [weak self] in
                await self?.controller?.handleMemoryPressure(isCritical: isCritical)
                Self.relieveAllocatorPressure()
            }
        }
        source.resume()
        memoryPressureSource = source
    }

    static func relieveAllocatorPressure() {
        DispatchQueue.global(qos: .utility).async {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private static func thermalCondition(
        for state: ProcessInfo.ThermalState
    ) -> SystemThermalCondition {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .critical
        }
    }
}
