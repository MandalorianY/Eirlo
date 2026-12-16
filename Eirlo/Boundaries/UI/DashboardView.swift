import SwiftUI

struct DashboardView: View {
    static let minimumWidth: CGFloat = 1_040
    static let minimumHeight: CGFloat = 600

    @Environment(DashboardController.self) private var controller
    @State private var selectedSection: DashboardSection = .overview
    @State private var isApplying = false
    @State private var showsQuickStart: Bool

    init(showQuickStart: Bool = false) {
        _showsQuickStart = State(initialValue: showQuickStart)
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(selectedSection: $selectedSection)
        } detail: {
            Group {
                switch selectedSection {
                case .overview:
                    OverviewScreen()
                        .disabled(controller.isPreparingFanControl)
                case .curves:
                    CurvesScreen(isApplying: $isApplying)
                        .disabled(controller.isPreparingFanControl)
                case .settings:
                    SettingsScreen()
                case .about:
                    AboutScreen()
                }
            }
            .toolbar {
                if selectedSection != .overview, let title = controller.fanControlProgressTitle {
                    ToolbarItem {
                        FanControlProgress(title: title)
                    }
                }
                if selectedSection == .overview || selectedSection == .curves {
                    ToolbarItem {
                        Button {
                            Task { await controller.refresh() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .disabled(controller.isPreparingFanControl)
                        .accessibilityIdentifier("toolbar.refresh")
                    }
                }
                if controller.telemetry.hasFans {
                    ToolbarItem {
                        CoolingPresetMenu(applyPreset: applyPreset)
                            .disabled(isApplying || controller.isPreparingFanControl)
                    }
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: controller.telemetry.hasFans && !controller.controlAccess.isEnabled, initial: true) {
            if controller.telemetry.hasFans && !controller.controlAccess.isEnabled { showsQuickStart = true }
        }
        .sheet(isPresented: $showsQuickStart) {
            QuickStartGuide(startAtSetup: controller.telemetry.hasFans && !controller.controlAccess.isEnabled)
        }
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
        .monitoringTelemetry(id: "dashboard", demand: selectedSection == .overview ? .full : .none)
    }

    private func applyPreset(_ id: UUID?) async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        if let id {
            await controller.applyPresetAndRefresh(id)
        } else {
            await controller.applyPersonalisedAndRefresh()
        }
    }
}
