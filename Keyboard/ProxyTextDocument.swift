import KeyboardCore
import UIKit

/// Adapts the host app's `UITextDocumentProxy` to the engine's `TextDocument`.
@MainActor
final class ProxyTextDocument: TextDocument {
    private let proxy: () -> UITextDocumentProxy

    init(proxy: @escaping () -> UITextDocumentProxy) {
        self.proxy = proxy
    }

    var documentContextBeforeInput: String? { proxy().documentContextBeforeInput }
    var documentContextAfterInput: String? { proxy().documentContextAfterInput }
    var selectedText: String? { proxy().selectedText }
    var hasText: Bool { proxy().hasText }
    /// UIKit declares this as never missing, but on a device the host leaves it out while the
    /// keyboard first loads, and turning that missing value into a Swift `UUID` stops the
    /// keyboard. So it is read as an Objective-C object, which may be missing.
    var documentIdentifier: UUID? {
        let p = proxy()
        let selector = NSSelectorFromString("documentIdentifier")
        guard p.responds(to: selector), let value = p.perform(selector)?.takeUnretainedValue() else { return nil }
        return (value as? NSUUID).map { $0 as UUID }
    }

    var traits: TextFieldTraits {
        let p = proxy()
        return TextFieldTraits(
            keyboardType: Self.keyboardType(p.keyboardType ?? .default),
            autocorrection: Self.autocorrection(p.autocorrectionType ?? .default),
            autocapitalisation: Self.autocapitalisation(p.autocapitalizationType ?? .sentences),
            returnKey: Self.returnKey(p.returnKeyType ?? .default),
            contentType: Self.contentType(p.textContentType ?? nil),
            isSecureEntry: p.isSecureTextEntry ?? false
        )
    }

    func insertText(_ text: String) { proxy().insertText(text) }
    func deleteBackward() { proxy().deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { proxy().adjustTextPosition(byCharacterOffset: offset) }

    // MARK: Trait mapping

    static func keyboardType(_ type: UIKeyboardType) -> FieldKeyboardType {
        switch type {
        case .asciiCapable: .asciiCapable
        case .numbersAndPunctuation: .numbersAndPunctuation
        case .URL: .url
        case .numberPad: .numberPad
        case .phonePad: .phonePad
        case .namePhonePad: .namePhonePad
        case .emailAddress: .emailAddress
        case .decimalPad: .decimalPad
        case .twitter: .twitter
        case .webSearch: .webSearch
        case .asciiCapableNumberPad: .asciiCapableNumberPad
        default: .default
        }
    }

    static func contentType(_ type: UITextContentType?) -> FieldContentType? {
        guard let type else { return nil }
        switch type {
        case .password: return .password
        case .newPassword: return .newPassword
        case .username: return .username
        case .oneTimeCode: return .oneTimeCode
        case .creditCardNumber: return .creditCardNumber
        case .creditCardSecurityCode: return .creditCardSecurityCode
        case .creditCardExpiration: return .creditCardExpiration
        case .creditCardExpirationMonth: return .creditCardExpirationMonth
        case .creditCardExpirationYear: return .creditCardExpirationYear
        case .creditCardName: return .creditCardName
        case .creditCardGivenName: return .creditCardGivenName
        case .creditCardMiddleName: return .creditCardMiddleName
        case .creditCardFamilyName: return .creditCardFamilyName
        case .creditCardType: return .creditCardType
        case .emailAddress: return .emailAddress
        case .URL: return .url
        default: return .other
        }
    }

    static func autocorrection(_ type: UITextAutocorrectionType) -> FieldAutocorrection {
        switch type {
        case .yes: .yes
        case .no: .no
        default: .default
        }
    }

    static func autocapitalisation(_ type: UITextAutocapitalizationType) -> FieldAutocapitalisation {
        switch type {
        case .none: .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
    }

    static func returnKey(_ type: UIReturnKeyType) -> FieldReturnKey {
        switch type {
        case .go: .go
        case .google: .google
        case .join: .join
        case .next: .next
        case .route: .route
        case .search: .search
        case .send: .send
        case .yahoo: .yahoo
        case .done: .done
        case .emergencyCall: .emergencyCall
        case .continue: .continue
        default: .default
        }
    }
}
