import SwiftUI

enum SettingsLayout {
    static let controlWidth: CGFloat = 220
    static let iconSize: CGFloat = 42
    static let rowSpacing: CGFloat = 16
    static let dividerInset = EirloTheme.cardPadding + iconSize + rowSpacing
}

struct SettingsSection<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let content: Content

    init(
        title: LocalizedStringKey,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.title3.bold())

            VStack(spacing: 0) {
                content
            }
            .cardSurface(padding: 0)
        }
    }
}

struct SettingsRowLabel<Accessory: View>: View {
    let title: LocalizedStringKey
    let detail: String
    let systemImage: String
    let accessory: Accessory

    init(
        title: LocalizedStringKey,
        detail: String,
        systemImage: String,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: SettingsLayout.rowSpacing) {
            Image(systemName: systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.cyan)
                .frame(width: SettingsLayout.iconSize, height: SettingsLayout.iconSize)
                .background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 24)
            accessory
                .controlSize(.regular)
        }
        .padding(EirloTheme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsBackground: View {
    var body: some View {
        LinearGradient(
            colors: [Color(nsColor: .windowBackgroundColor), .cyan.opacity(0.035)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}
