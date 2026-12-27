import AppKit
import SwiftUI

/// Native search field: built-in clear button, Escape to clear, and VoiceOver search semantics.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String
    var accessibilityLabel: String
    /// Moves keyboard focus here whenever the value changes.
    var focusRequests: Int
    /// Choices offered under the field while typing. Shown on macOS 15 and later.
    var suggestions: (String) -> [Suggestion] = { _ in [] }
    var onChooseSuggestion: (String) -> Void = { _ in }

    struct Suggestion {
        var title: String
        var detail: String
        var image: NSImage?
    }

    func makeCoordinator() -> Coordinator { Coordinator(self, focusRequests: focusRequests) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        field.placeholderString = prompt
        if #available(macOS 15, *) { field.suggestionsDelegate = context.coordinator }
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

@available(macOS 15, *)
extension SearchField.Coordinator: NSTextSuggestionsDelegate {
    typealias SuggestionItemType = String

    func textField(_ textField: NSTextField, provideUpdatedSuggestions responseHandler: @escaping (ItemResponse) -> Void) {
        let items = parent.suggestions(textField.stringValue).map { suggestion in
            var item = Item(representedValue: suggestion.title, title: suggestion.title)
            item.secondaryTitle = suggestion.detail
            item.image = suggestion.image
            return item
        }
        var response = ItemResponse(itemSections: items.isEmpty ? [] : [ItemSection(title: "Show only this vendor", items: items)])
        response.phase = .final
        responseHandler(response)
    }

    // Typing keeps what the person typed; only choosing a row applies the vendor.
    func textField(_ textField: NSTextField, textCompletionFor item: Item) -> String? { nil }

    func textField(_ textField: NSTextField, didSelect item: Item) {
        parent.onChooseSuggestion(item.representedValue)
        textField.stringValue = ""
    }
}
