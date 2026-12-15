import SwiftUI

struct EirloAppIcon: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct EirloBrand: View {
    var body: some View {
        HStack(spacing: 11) {
            EirloAppIcon(size: 38)
            Text(AppInformation.name)
                .font(.headline)
        }
    }
}

struct SidebarView: View {
    @Binding var selectedSection: DashboardSection

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EirloBrand()
                .padding(.horizontal, 16)
                .padding(.vertical, 18)

            List(DashboardSection.allCases, selection: $selectedSection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
                    .accessibilityIdentifier("sidebar.\(section.rawValue.lowercased())")
            }
            .listStyle(.sidebar)
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 240)
    }
}
