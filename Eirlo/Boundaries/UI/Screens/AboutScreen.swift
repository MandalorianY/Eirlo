import SwiftUI

struct AboutScreen: View {
    @Environment(DashboardController.self) private var controller
    @State private var report: SupportReport?
    @Environment(ApplicationSettingsController.self) private var applicationSettings

    var body: some View {
        DashboardPage {
            DashboardPageTitle("About")

            HStack(alignment: .top, spacing: 16) {
                EirloAppIcon(size: 64)

                VStack(alignment: .leading, spacing: 5) {
                    Text(AppInformation.name)
                        .font(.title.bold())
                        .fontDesign(.rounded)
                    Text("Version \(AppInformation.version) (\(AppInformation.build))")
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("about.version")
                    Text("Monitor temperatures and adjust your Mac’s fans.")
                        .foregroundStyle(.secondary)

                    HStack(spacing: 16) {
                        Link("Project on GitHub", destination: AppInformation.projectURL)
                        Link("Report an Issue", destination: AppInformation.projectURL.appending(path: "issues"))
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            SettingsSection(
                title: "Updates",
                systemImage: "arrow.triangle.2.circlepath"
            ) {
                CurrentVersionRow(
                    supportsUpdates: applicationSettings.supportsUpdates,
                    canCheckForUpdates: applicationSettings.canCheckForUpdates,
                    lastCheckDate: applicationSettings.lastUpdateCheckDate,
                    checkForUpdates: applicationSettings.checkForUpdates
                )
            }

            SettingsRowLabel(
                title: "Diagnostics",
                detail: String(localized: "Review the report before sharing it. Eirlo never sends it automatically."),
                systemImage: "doc.text.magnifyingglass"
            ) {
                Button("Review report") {
                    report = SupportReport(
                        fanCount: controller.telemetry.fanInventory.count,
                        simulated: controller.windowState?.isSimulated == true,
                        access: controller.controlAccess,
                        issue: controller.issue
                    )
                }
                .accessibilityIdentifier("about.reviewReport")
            }
            .cardSurface(padding: 0)
            .sheet(item: $report) { reportPreview($0.text) }

            Text("© \(AppInformation.currentYear) Eirlo")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .background(SettingsBackground())
        .navigationTitle("About")
        .accessibilityIdentifier("screen.about")
    }

    private func reportPreview(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Diagnostics").font(.title2.bold())
            Text("Only the information below will be copied. No logs, serial numbers or profile names are included.")
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: text)
                .font(.body.monospaced())
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("about.reportContent")
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
            HStack {
                Spacer()
                Button("Cancel") { report = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Copy diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    report = nil
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("about.copyReport")
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

enum AppInformation {
    static let projectURL = URL(string: "https://github.com/MandalorianY/Eirlo")!
    static let name = value(for: "CFBundleDisplayName", fallback: "Eirlo")
    static let version = value(for: "CFBundleShortVersionString", fallback: "0.1.0")
    static let build = value(for: "CFBundleVersion", fallback: "1")
    static let currentYear = Date.now.formatted(.dateTime.year())

    private static func value(for key: String, fallback: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? fallback
    }
}
