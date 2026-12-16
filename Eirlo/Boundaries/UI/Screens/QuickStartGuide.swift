import SwiftUI

struct QuickStartGuide: View {
    static let previewHeight: CGFloat = 234

    private enum Step { case menu, setup, presets, curve }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DashboardController.self) private var controller
    @Environment(ApplicationSettingsController.self) private var settings
    @AppStorage(AppPreferenceKey.showsLiveMenuBarTemperature) private var showsTemperature = false
    @State private var setupFirst: Bool
    @State private var step: Step
    @State private var requestingAccess = false
    @State private var attemptedSetup = false
    @State private var exampleTemperature = 58.0

    init(startAtSetup: Bool = false) {
        _setupFirst = State(initialValue: startAtSetup)
        _step = State(initialValue: startAtSetup ? .setup : .menu)
    }

    private var hasFans: Bool { controller.telemetry.hasFans }
    private var access: HardwareControlAccess { controller.controlAccess }
    private var steps: [Step] {
        guard hasFans else { return [.menu, .setup] }
        return setupFirst ? [.setup, .menu, .presets, .curve] : [.menu, .setup, .presets, .curve]
    }
    private var position: Int { steps.firstIndex(of: step) ?? 1 }
    private var needsHelper: Bool {
        hasFans && (!access.isEnabled || requestingAccess || controller.isPreparingFanControl)
    }

    private var canFinish: Bool {
        !needsHelper && !controller.isPreparingFanControl && controller.issue != .fanTelemetryUnavailable
    }

    private func finish() {
        guard canFinish else { return }
        controller.windowRemote?.send(.completedQuickStart)
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                EirloBrand()
                Divider().frame(height: 16).padding(.horizontal, 4)
                Text("Quick start").font(.headline)
                Text("\(position + 1) of \(steps.count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                if canFinish && step != steps.last {
                    Button("Skip", action: finish)
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("guide.skip")
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                switch step {
                case .menu: menu
                case .setup: setup
                case .presets: presets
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
        .interactiveDismissDisabled()
        .onExitCommand(perform: finish)
        .onChange(of: needsHelper) {
            if needsHelper && (setupFirst || position > 1) { step = .setup }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: step)
        .onChange(of: steps) {
            if !steps.contains(step) { step = .setup }
        }
    }

    private var navigation: some View {
        HStack(spacing: 10) {
            if position > 0 {
                Button("Back") { step = steps[position - 1] }
                    .accessibilityIdentifier("guide.back")
            }
            Spacer()
            if step == .setup && needsHelper {
                // Installation is always explicit, never the default Return action.
                Button(setupActionTitle, action: requestAccess)
                    .buttonStyle(.borderedProminent)
                    .disabled(requestingAccess || controller.isPreparingFanControl || controller.criticalWarningMessage != nil)
                    .accessibilityIdentifier("guide.enableControl")
            } else {
                Button(step == steps.last ? "Done" : "Next") {
                    if position + 1 >= steps.count {
                        finish()
                    } else {
                        step = steps[position + 1]
                    }
                }
                .disabled((step == .setup || step == steps.last) && !canFinish)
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
            GuideHeading("Set up fan control", detail: attemptedSetup && !requestingAccess
                         ? String(localized: "Setup didn’t finish. Open Eirlo from Applications and try again.")
                         : String(localized: "Open Eirlo from Applications, then install the helper. macOS will ask for administrator approval."))
            GuideDemo(scene: .installer)
            Label(requestingAccess ? String(localized: "Checking fan control…") : HardwareControlAccess.localHelperMessage,
                  systemImage: "lock")
        } else if let progress = controller.fanControlProgressTitle {
            GuideHeading("Checking fan control", detail: String(localized: "Wait while Eirlo checks the helper."))
            GuideDemo(scene: .menu, showsTemperature: showsTemperature)
            FanControlProgress(title: progress)
        } else if access.isEnabled {
            GuideHeading("Fan control is available", detail: String(localized: "Eirlo can control your fans. You don’t need to change anything in System Settings."))
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity, minHeight: Self.previewHeight)
                .accessibilityHidden(true)
        } else {
            GuideHeading("Set up fan control", detail: approvalInstructions)
            GuideDemo(scene: .approval)
            Label(accessStatus, systemImage: "lock")
                .accessibilityIdentifier("guide.accessStatus")
        }
    }

    @ViewBuilder private var presets: some View {
        GuideHeading("Profiles", detail: String(localized: "In Overview, choose Balanced to adjust fan speed automatically as temperatures change. Choose System to return control to macOS."))
        GuideDemo(scene: .presets)
    }

    private var accessStatus: String {
        if requestingAccess { return String(localized: "Checking fan control…") }
        if access == .requiresApproval { return String(localized: "Waiting for approval in System Settings") }
        if controller.issue == .fanControlHelperUnavailable { return String(localized: "Helper not responding") }
        return String(localized: "Fan control must be enabled to continue.")
    }

    private var setupActionTitle: String {
        if requestingAccess { return String(localized: "Checking…") }
        if controller.isPreparingFanControl { return String(localized: "Checking…") }
        if access == .localHelperUnavailable { return String(localized: "Install Helper") }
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
            return String(localized: "Setup didn’t finish. Open Eirlo from Applications and try again.")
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
