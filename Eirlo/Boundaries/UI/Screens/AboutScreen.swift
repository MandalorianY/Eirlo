import SwiftUI

struct AboutScreen: View {
    @Environment(ApplicationSettingsController.self) private var applicationSettings

    var body: some View {
        DashboardPage {
            DashboardPageTitle("About")

            HStack(alignment: .top, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(AppInformation.name)
                        .font(.title.bold())
                    Text("Version \(AppInformation.version) (\(AppInformation.build))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("about.version")
                    Text("Quiet, clear thermal control for your Mac.")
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
                    canCheckForUpdates: applicationSettings.canCheckForUpdates,
                    lastCheckDate: applicationSettings.lastUpdateCheckDate,
                    checkForUpdates: applicationSettings.checkForUpdates
                )
            }

            Text("© \(AppInformation.currentYear) Eirlo")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
        }
        .background(SettingsBackground())
        .navigationTitle("About")
        .accessibilityIdentifier("screen.about")
    }
}

enum AppInformation {
    static let projectURL = URL(string: "https://github.com/MandalorianY/Eirlo")!
    static let name = value(for: "CFBundleDisplayName", fallback: "Eirlo")
    static let version = value(for: "CFBundleShortVersionString", fallback: "0.1.0")
    static let build = value(for: "CFBundleVersion", fallback: "1")
    static let currentYear = Calendar.current.component(.year, from: .now).formatted()

    private static func value(for key: String, fallback: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? fallback
    }
}
