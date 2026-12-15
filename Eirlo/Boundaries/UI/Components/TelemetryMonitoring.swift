import AppKit

#if EIRLO_DASHBOARD_PROCESS
import SwiftUI

extension View {
    func monitoringTelemetry(id: String, demand: TelemetryDemand) -> some View {
        background(TelemetryMonitoringView(id: id, demand: demand))
    }
}

private struct TelemetryMonitoringView: NSViewRepresentable {
    typealias VisibilityView = TelemetryMonitoring.VisibilityView

    @Environment(DashboardController.self) private var controller
    let id: String
    let demand: TelemetryDemand

    func makeNSView(context: Context) -> VisibilityView {
        VisibilityView(controller: controller, id: "\(id).\(UUID())", demand: demand)
    }

    func updateNSView(_ view: VisibilityView, context: Context) {
        view.demand = demand
        view.scheduleVisibilityUpdate()
    }

    static func dismantleNSView(_ view: VisibilityView, coordinator: ()) {
        view.stopMonitoring()
    }
}
#endif

enum TelemetryMonitoring {
    final class VisibilityView: NSView {
        private let controller: DashboardController
        private let monitoringID: String
        private var isClosing = false
        var demand: TelemetryDemand

        init(controller: DashboardController, id: String, demand: TelemetryDemand) {
            self.controller = controller
            monitoringID = id
            self.demand = demand
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            isClosing = false
            if let window {
                for name in [NSWindow.didChangeOcclusionStateNotification,
                             NSWindow.didMiniaturizeNotification,
                             NSWindow.didDeminiaturizeNotification] {
                    NotificationCenter.default.addObserver(
                        self, selector: #selector(scheduleVisibilityUpdate), name: name, object: window
                    )
                }
                NotificationCenter.default.addObserver(
                    self, selector: #selector(stopMonitoring),
                    name: NSWindow.willCloseNotification, object: window
                )
            }
            scheduleVisibilityUpdate()
        }

        @objc func scheduleVisibilityUpdate() {
            // Hosting views can attach while SwiftUI is updating its hierarchy.
            DispatchQueue.main.async { [weak self] in self?.updateVisibility() }
        }

        @objc func stopMonitoring() {
            isClosing = true
            NotificationCenter.default.removeObserver(self)
            controller.interfaceDidDisappear(monitoringID)
        }

        private func updateVisibility() {
            if !isClosing, let window, window.isVisible, !window.isMiniaturized,
               window.occlusionState.contains(.visible) {
                controller.interfaceDidAppear(monitoringID, demand: demand)
            } else {
                controller.interfaceDidDisappear(monitoringID)
            }
        }
    }
}
