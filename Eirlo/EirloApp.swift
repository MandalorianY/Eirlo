import AppKit

@main
@MainActor
struct EirloApp {
    static func main() {
        #if !EIRLO_DASHBOARD_PROCESS
        // The installer runs this short-lived probe as the original user, never as root.
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-update-connection"]) {
            guard getuid() != 0 else { exit(EXIT_FAILURE) }
            Task {
                let client = EirloFanXPCClient()
                do {
                    try await client.checkAvailability()
                    client.disconnect()
                    exit(EXIT_SUCCESS)
                } catch {
                    exit(EXIT_FAILURE)
                }
            }
            dispatchMain()
        }
        #endif
        #if DEBUG && !EIRLO_DASHBOARD_PROCESS
        // Simulation has a separate preferences suite. Mirror its language for this
        // process only, before AppKit loads the menu or resolves localized strings.
        if AppPreferences.store !== UserDefaults.standard, !CommandLine.arguments.contains("-AppleLanguages") {
            let language = AppLanguage.selection(in: AppPreferences.store, domain: AppPreferences.domain)
            if language != .system {
                var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
                arguments["AppleLanguages"] = [language.rawValue]
                UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            }
        }
        #endif
        // The menu bar can start without creating a SwiftUI scene or view graph.
        let app = NSApplication.shared
        let delegate = AppLifecycleDelegate()
        #if EIRLO_DASHBOARD_PROCESS
        guard let channel = try? DashboardSocket.connectFromArguments() else { return }
        let remote = DashboardRemote(channel: channel)
        let controller = DashboardController(
            gateway: DashboardDisplayGateway(),
            repository: InMemoryPresetRepository()
        )
        controller.windowRemote = remote
        delegate.configure(
            controller: controller,
            applicationSettings: ApplicationSettingsController(windowRemote: remote),
            windowRemote: remote
        )
        #else
        delegate.configure(
            controller: AppComposition.controller,
            applicationSettings: ApplicationSettingsController()
        )
        #endif
        app.delegate = delegate
        installMainMenu(in: app, delegate: delegate)
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func installMainMenu(in app: NSApplication, delegate: AppLifecycleDelegate) {
        let mainMenu = NSMenu()

        func addMenu(_ title: String) -> NSMenu {
            let item = mainMenu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }

        let appMenu = addMenu("Eirlo")
        appMenu.addItem(
            withTitle: String(localized: "About Eirlo"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: String(localized: "Settings…"), action: #selector(AppLifecycleDelegate.openSettings), keyEquivalent: ",")
        settings.target = delegate
        appMenu.addItem(.separator())
        app.servicesMenu = NSMenu(title: String(localized: "Services"))
        appMenu.addItem(withTitle: String(localized: "Services"), action: nil, keyEquivalent: "").submenu = app.servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Hide Eirlo"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(
            withTitle: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: String(localized: "Quit Eirlo"), action: #selector(AppLifecycleDelegate.quitEirlo), keyEquivalent: "q")
        quit.target = delegate

        let fileMenu = addMenu(String(localized: "File"))
        fileMenu.addItem(withTitle: String(localized: "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenu = addMenu(String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowMenu = addMenu(String(localized: "Window"))
        windowMenu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        app.windowsMenu = windowMenu

        app.mainMenu = mainMenu
    }
}
