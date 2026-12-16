import KeyboardCore
import UIKit

/// Lets the typing engine edit a `UITextView` directly, the way the extension edits a host app's
/// field through `UITextDocumentProxy`.
@MainActor
final class TextViewDocument: TextDocument {
    private weak var textView: UITextView?
    /// True while the keyboard itself is changing the text, so the change isn't reported back
    /// to the engine as an outside edit.
    private(set) var isEditing = false

    init(textView: UITextView) {
        self.textView = textView
    }

    /// One field for as long as this document lasts.
    let documentIdentifier: UUID? = UUID()

    private var text: NSString { (textView?.text ?? "") as NSString }
    var hasText: Bool { text.length > 0 }
    private var selection: NSRange { textView?.selectedRange ?? NSRange(location: 0, length: 0) }

    var documentContextBeforeInput: String? {
        guard textView != nil else { return nil }
        let range = selection
        return text.substring(to: min(range.location, text.length))
    }

    var documentContextAfterInput: String? {
        guard textView != nil else { return nil }
        let end = min(NSMaxRange(selection), text.length)
        return text.substring(from: end)
    }

    var selectedText: String? {
        let range = selection
        guard range.length > 0, NSMaxRange(range) <= text.length else { return nil }
        return text.substring(with: range)
    }

    var traits: TextFieldTraits {
        guard let textView else { return TextFieldTraits() }
        return TextFieldTraits(
            keyboardType: Self.keyboardType(textView.keyboardType),
            autocorrection: textView.autocorrectionType == .no ? .no : (textView.autocorrectionType == .yes ? .yes : .default),
            autocapitalisation: Self.autocapitalisation(textView.autocapitalizationType),
            returnKey: textView.returnKeyType == .default ? .default : .done
        )
    }

    func insertText(_ text: String) {
        edit { $0.insertText(text) }
    }

    func deleteBackward() {
        edit { $0.deleteBackward() }
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        edit { textView in
            let range = textView.selectedRange
            let start = offset < 0 ? range.location : NSMaxRange(range)
            let location = min(max(0, start + offset), (textView.text as NSString).length)
            textView.selectedRange = NSRange(location: location, length: 0)
        }
    }

    private func edit(_ change: (UITextView) -> Void) {
        guard let textView else { return }
        isEditing = true
        change(textView)
        isEditing = false
    }

    private static func keyboardType(_ type: UIKeyboardType) -> FieldKeyboardType {
        switch type {
        case .URL: .url
        case .emailAddress: .emailAddress
        case .webSearch: .webSearch
        case .numberPad: .numberPad
        case .decimalPad: .decimalPad
        default: .default
        }
    }

    private static func autocapitalisation(_ type: UITextAutocapitalizationType) -> FieldAutocapitalisation {
        switch type {
        case .none: .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
    }
}
