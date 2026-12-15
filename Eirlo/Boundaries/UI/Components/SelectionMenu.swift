import SwiftUI

struct SelectionMenu<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let selectedTitle: String
    @ViewBuilder let options: Options

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                options
            }
            .pickerStyle(.inline)
        } label: {
            Text(selectedTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .menuStyle(.borderedButton)
        .controlSize(.regular)
        .help(selectedTitle)
        .accessibilityLabel(Text(title))
        .accessibilityValue(selectedTitle)
    }
}
