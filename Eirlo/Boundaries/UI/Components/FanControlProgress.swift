import SwiftUI

struct FanControlProgress: View {
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.small)
                .accessibilityLabel(title)

            Text(title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}
