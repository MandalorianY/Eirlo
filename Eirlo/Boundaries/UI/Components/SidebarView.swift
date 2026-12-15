import SwiftUI

struct SidebarView: View {
    @Binding var selectedSection: DashboardSection

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)
                Text("Eirlo")
                    .font(.headline)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)

            List(DashboardSection.allCases, selection: $selectedSection) { section in
                Label(section.rawValue, systemImage: section.symbol)
                    .tag(section)
                    .accessibilityIdentifier("sidebar.\(section.rawValue.lowercased())")
            }
            .listStyle(.sidebar)
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 240)
    }
}
