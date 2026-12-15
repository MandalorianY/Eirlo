import SwiftUI

struct QuickStartGuide: View {
    static let previewHeight: CGFloat = 234

    private enum Step: Int { case menu = 1, setup, curve }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DashboardController.self) private var controller
    @Environment(ApplicationSettingsController.self) private var settings
    @AppStorage(AppPreferenceKey.showsLiveMenuBarTemperature) private var showsTemperature = false
    @State private var step: Step
    @State private var requestingAccess = false
    @State private var attemptedSetup = false
    @State private var showingPermission = false
    @State private var exampleTemperature = 58.0

    init(startAtSetup: Bool = false) {
        _step = State(initialValue: startAtSetup ? .setup : .menu)
    }

    private var hasFans: Bool { controller.telemetry.hasFans }
    private var access: HardwareControlAccess { controller.controlAccess }
    private var lastStep: Step { hasFans ? .curve : .setup }
    private var offersSetup: Bool {
        step == .setup && hasFans && access.offersSetup && controller.fanControlProgressTitle == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                EirloBrand()
                Divider().frame(height: 16).padding(.horizontal, 4)
                Text("Quick start").font(.headline)
                Text("\(step.rawValue) of \(lastStep.rawValue)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                if step != lastStep {
                    Button(step == .menu ? "Skip guide" : "Close guide") { dismiss() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("guide.skip")
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                switch step {
                case .menu: menu
                case .setup: setup
                case .curve: QuickStartCurve(temperature: $exampleTemperature)
                }
            }
            .id(step)
            .transition(.opacity)
            .frame(maxWidth: .infinity, minHeight: Self.previewHeight + 152, alignment: .topLeading)

            if let warning = controller.criticalWarningMessage {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            navigation
        }
        .padding(.horizontal, EirloTheme.pagePadding)
        .padding(.vertical, EirloTheme.sectionSpacing)
        .frame(width: 556)
        .background(OverviewBackground())
        .onExitCommand { dismiss() }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: step)
        .onChange(of: hasFans) {
            if !hasFans && step == .curve { step = .setup }
        }
    }

    private var navigation: some View {
        HStack(spacing: 10) {
            if step != .menu {
                Button("Back") { step = step == .curve ? .setup : .menu }
                    .accessibilityIdentifier("guide.back")
            }
            Spacer()
            if offersSetup {
                // Return must not register the helper without an explicit choice.
                Button("Skip setup") { step = .curve }
                    .accessibilityIdentifier("guide.next")
                    .disabled(requestingAccess)
                Button(setupActionTitle, action: requestAccess)
                    .buttonStyle(.borderedProminent)
                    .disabled(requestingAccess || controller.criticalWarningMessage != nil)
                    .accessibilityIdentifier("guide.enableControl")
            } else {
                Button(step == lastStep ? "Done" : "Next") {
                    if step == lastStep { dismiss() }
                    else { step = step == .menu ? .setup : .curve }
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("guide.next")
            }
        }
        .controlSize(.large)
    }

    @ViewBuilder private var menu: some View {
        GuideHeading("Find Eirlo in the menu bar",
                     detail: String(localized: "Click the fan icon to check CPU and GPU temperatures. Choose Open Dashboard to see all sensors and adjust cooling."))
        GuideDemo(scene: .menu, showsTemperature: showsTemperature)
        Toggle("Show the temperature next to the fan icon", isOn: Binding(
            get: { showsTemperature },
            set: { enabled in
                showsTemperature = enabled
                settings.changeWindowPreference(.liveMenuTemperature(enabled))
            }
        ))
        .toggleStyle(.switch)
        .accessibilityLabel("Show the temperature next to the fan icon")
        .accessibilityIdentifier("guide.liveTemperature")
    }

    @ViewBuilder private var setup: some View {
        if !hasFans {
            GuideHeading("Temperature monitoring", detail: controller.issue == .fanTelemetryUnavailable
                         ? String(localized: "Fan readings are unavailable. Check Overview again later. You can still monitor temperatures without the helper.")
                         : String(localized: "No fans detected. You can still monitor temperatures without the helper. Choose which readings to show in the menu bar in Settings."))
            GuideDemo(scene: .menu, showsTemperature: showsTemperature)
        } else if access == .localHelperUnavailable {
            GuideHeading("Monitor temperatures without the helper",
                         detail: String(localized: "Temperature monitoring is ready. To control fans, open Install Eirlo.command from a trusted, extracted ZIP and follow the prompts."))
            GuideDemo(scene: .installer)
            Label("This version can’t install the helper from within Eirlo.", systemImage: "info.circle")
        } else if let progress = controller.fanControlProgressTitle {
            GuideHeading("Checking fan control", detail: String(localized: "You can keep exploring while Eirlo checks the helper."))
            GuideDemo(scene: .menu, showsTemperature: showsTemperature)
            FanControlProgress(title: progress)
        } else if access.isEnabled {
            GuideHeading("Fan control is available", detail: showingPermission
                         ? String(localized: "In System Settings → General → Login Items & Extensions, look for Eirlo under \(HardwareControlAccess.backgroundActivityTitle). Open at Login is a separate setting.")
                         : String(localized: "In Overview, choose Balanced to adjust fan speed automatically as temperatures change. Choose System to return control to macOS."))
            GuideDemo(scene: showingPermission ? .approval : .presets)
            Button(showingPermission ? "Show presets" : "Where do I allow background activity?") {
                showingPermission.toggle()
            }
            .accessibilityIdentifier("guide.permissionLocation")
        } else {
            GuideHeading("Fan control is optional", detail: approvalInstructions)
            GuideDemo(scene: .approval)
            Label(accessStatus, systemImage: "lock")
                .accessibilityIdentifier("guide.accessStatus")
        }
    }

    private var accessStatus: String {
        if requestingAccess { return String(localized: "Checking fan control…") }
        if access == .requiresApproval { return String(localized: "Waiting for approval in System Settings") }
        if controller.issue == .fanControlHelperUnavailable { return String(localized: "Helper not responding") }
        return String(localized: "Fan control is off. You can still monitor temperatures.")
    }

    private var setupActionTitle: String {
        if requestingAccess { return String(localized: "Checking…") }
        if controller.issue == .fanControlHelperUnavailable && access != .requiresApproval { return String(localized: "Try again") }
        return access.setupActionTitle
    }

    private func requestAccess() {
        requestingAccess = true
        Task {
            await controller.requestControlAccess()
            attemptedSetup = true
            requestingAccess = false
        }
    }

    private var approvalInstructions: String {
        if access == .requiresApproval {
            return String(localized: "In System Settings → General → Login Items & Extensions, turn on Eirlo under \(HardwareControlAccess.backgroundActivityTitle), then return here.")
        }
        if controller.issue == .fanControlHelperUnavailable {
            return String(localized: "Check EirloFanHelper in System Settings → General → Login Items & Extensions. Try again using the account you used to install it.")
        }
        if attemptedSetup && !requestingAccess {
            return String(localized: "Setup didn’t finish. Make sure Eirlo is in Applications and try again. You can skip this step and keep monitoring temperatures.")
        }
        return String(localized: "To change fan speeds, enable the helper. If prompted, go to System Settings → General → Login Items & Extensions and allow Eirlo under \(HardwareControlAccess.backgroundActivityTitle).")
    }
}

struct GuideHeading: View {
    let title: LocalizedStringKey
    let detail: String

    init(_ title: LocalizedStringKey, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DashboardPageTitle(title)
            Text(detail)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 94, alignment: .topLeading)
    }
}
