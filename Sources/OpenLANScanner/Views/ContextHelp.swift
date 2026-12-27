import SwiftUI

/// Standard help button that opens a short explanation where it is needed.
@MainActor
struct ContextHelp: View {
    let title: String
    let text: String
    @State private var isPresented = false

    var body: some View {
        HelpLink { isPresented = true }
            .controlSize(.small)
            .accessibilityLabel("Help: \(title)")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: OLSTheme.controlGap) {
                    Text(title).font(.headline)
                    Text(text).fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 280, alignment: .leading)
                .padding(OLSTheme.contentInset)
            }
    }
}
