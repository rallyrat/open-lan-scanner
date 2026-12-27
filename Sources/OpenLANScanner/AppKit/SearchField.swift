import AppKit
import SwiftUI

/// Native search field: built-in clear button, Escape to clear, and VoiceOver search semantics.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var accessibilityLabel: String
    /// Moves keyboard focus here whenever the value changes.
    var focusRequests: Int

    func makeCoordinator() -> Coordinator { Coordinator(self, focusRequests: focusRequests) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.placeholderString = prompt
        field.setAccessibilityLabel(accessibilityLabel)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.handledFocusRequests != focusRequests {
            context.coordinator.handledFocusRequests = focusRequests
            field.window?.makeFirstResponder(field)
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: SearchField
        var handledFocusRequests: Int

        init(_ parent: SearchField, focusRequests: Int) {
            self.parent = parent
            handledFocusRequests = focusRequests
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            parent.text = field.stringValue
        }
    }
}
