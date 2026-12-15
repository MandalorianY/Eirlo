import Foundation
import Observation
#if !EIRLO_DASHBOARD_PROCESS
import OSLog
import ServiceManagement
import Sparkle
#endif

#if EIRLO_DASHBOARD_PROCESS
@MainActor
@Observable
final class ApplicationSettingsController {
    private let windowRemote: DashboardRemote
    private(set) var launchesAtLogin = false
    private(set) var launchAtLoginError: String?
    private(set) var language = AppLanguage.system
    private(set) var supportsUpdates = false
    private(set) var canCheckForUpdates = false
    private(set) var lastUpdateCheckDate: Date?

    init(windowRemote: DashboardRemote) {
        self.windowRemote = windowRemote
    }

    func receiveWindowState(_ state: DashboardSettingsState) {
        if launchesAtLogin != state.launchesAtLogin { launchesAtLogin = state.launchesAtLogin }
        if launchAtLoginError != state.launchAtLoginError { launchAtLoginError = state.launchAtLoginError }
        if language != state.language { language = state.language }
        if supportsUpdates != state.supportsUpdates { supportsUpdates = state.supportsUpdates }
        if canCheckForUpdates != state.canCheckForUpdates { canCheckForUpdates = state.canCheckForUpdates }
        if lastUpdateCheckDate != state.lastUpdateCheckDate { lastUpdateCheckDate = state.lastUpdateCheckDate }
    }

    func changeWindowPreference(_ change: DashboardPreferenceChange) { windowRemote.send(.preference(change)) }
    func setLanguage(_ language: AppLanguage) { windowRemote.send(.language(language)) }
    func checkForUpdates() { windowRemote.send(.checkForUpdates) }
    func setLaunchesAtLogin(_ enabled: Bool) { windowRemote.send(.launchAtLogin(enabled)) }
    func refreshLaunchAtLoginStatus() { windowRemote.send(.refreshLogin) }
}
#else

@MainActor
@Observable
final class ApplicationSettingsController {
    private let updaterController: SPUStandardUpdaterController
    private let loginItemService: SMAppService
    private var updaterReadinessObservation: NSKeyValueObservation?
    private var lastUpdateCheckObservation: NSKeyValueObservation?
    private var updateSessionObservation: NSKeyValueObservation?
    private var hasStartedUpdater = false

    private(set) var launchesAtLogin = false
    private(set) var launchAtLoginRequiresApproval = false
    private(set) var launchAtLoginError: String?
    private(set) var language = AppLanguage.selection(
        in: AppPreferences.store, domain: AppPreferences.domain
    )
    let supportsUpdates = Bundle.main.object(forInfoDictionaryKey: "EirloUpdatesEnabled") as? String == "YES"
    private(set) var canCheckForUpdates: Bool
    private(set) var lastUpdateCheckDate: Date?

    var isUpdateSessionInProgress: Bool {
        updaterController.updater.sessionInProgress
    }

    init(loginItemService: SMAppService = .mainApp) {
        let updaterController = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.updaterController = updaterController
        self.loginItemService = loginItemService
        canCheckForUpdates = supportsUpdates && !CommandLine.arguments.contains("--uitesting")
            && ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        lastUpdateCheckDate = updaterController.updater.lastUpdateCheckDate
        refreshLaunchAtLoginStatus()
    }

    func setLanguage(_ language: AppLanguage) {
        language.save(in: AppPreferences.store)
        self.language = language
    }

    func checkForUpdates() {
        guard canCheckForUpdates else {
            AppLog.settings.warning("Ignored update check because the updater is not ready")
            return
        }
        AppLog.settings.notice("User requested an update check")
        if !hasStartedUpdater {
            // Sparkle's saved setting takes precedence over the Info.plist default.
            let updater = updaterController.updater
            if updater.automaticallyChecksForUpdates {
                updater.automaticallyChecksForUpdates = false
            }
            updaterController.startUpdater()
            guard updater.canCheckForUpdates else { return }
            hasStartedUpdater = true
            observeUpdaterState()
        }
        updaterController.checkForUpdates(nil)
    }

    func observeUpdateSession(_ onChange: @escaping @MainActor () -> Void) {
        updateSessionObservation = updaterController.updater.observe(\.sessionInProgress, options: .new) { _, _ in
            Task { @MainActor in onChange() }
        }
    }

    func setLaunchesAtLogin(_ isEnabled: Bool) {
        launchAtLoginError = nil
        do {
            if isEnabled {
                try loginItemService.register()
            } else {
                try loginItemService.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
            let errorType = AppLog.errorType(error)
            AppLog.settings.error(
                "Launch-at-login change failed requested=\(isEnabled) errorType=\(errorType, privacy: .public) error=\(error.localizedDescription, privacy: .private)"
            )
        }
        refreshLaunchAtLoginStatus()

        AppLog.settings.notice(
            "Launch-at-login requested=\(isEnabled) enabled=\(self.launchesAtLogin) requiresApproval=\(self.launchAtLoginRequiresApproval)"
        )

        if isEnabled, launchAtLoginRequiresApproval {
            launchAtLoginError = String(localized: "Allow Eirlo to open at login in System Settings → General → Login Items & Extensions.")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    func refreshLaunchAtLoginStatus() {
        switch loginItemService.status {
        case .enabled:
            launchesAtLogin = true
            launchAtLoginRequiresApproval = false
        case .requiresApproval:
            launchesAtLogin = true
            launchAtLoginRequiresApproval = true
        case .notRegistered, .notFound:
            launchesAtLogin = false
            launchAtLoginRequiresApproval = false
        @unknown default:
            launchesAtLogin = false
            launchAtLoginRequiresApproval = false
        }
    }

    private func observeUpdaterState() {
        updaterReadinessObservation = updaterController.updater.observe(
            \.canCheckForUpdates,
            options: [.initial, .new]
        ) { [weak self] _, change in
            guard let canCheckForUpdates = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.canCheckForUpdates = canCheckForUpdates
            }
        }

        lastUpdateCheckObservation = updaterController.updater.observe(
            \.lastUpdateCheckDate,
            options: [.initial, .new]
        ) { [weak self] _, change in
            Task { @MainActor [weak self] in
                self?.lastUpdateCheckDate = change.newValue ?? nil
            }
        }
    }
}
#endif
