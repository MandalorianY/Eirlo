import SwiftUI

struct DashboardPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: EirloTheme.sectionSpacing) {
                content
            }
            .padding(EirloTheme.pagePadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

struct DashboardPageTitle: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.largeTitle.bold())
            .fontDesign(.rounded)
            .accessibilityAddTraits(.isHeader)
    }
}
