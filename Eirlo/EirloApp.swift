import AppKit

@main
@MainActor
struct EirloApp {
    static func main() {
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
            withTitle: "About Eirlo", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(AppLifecycleDelegate.openSettings), keyEquivalent: ",")
        settings.target = delegate
        appMenu.addItem(.separator())
        app.servicesMenu = NSMenu(title: "Services")
        appMenu.addItem(withTitle: "Services", action: nil, keyEquivalent: "").submenu = app.servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Eirlo", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: "Quit Eirlo", action: #selector(AppLifecycleDelegate.quitEirlo), keyEquivalent: "q")
        quit.target = delegate

        let fileMenu = addMenu("File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let editMenu = addMenu("Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let windowMenu = addMenu("Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        app.windowsMenu = windowMenu

        app.mainMenu = mainMenu
    }
}
