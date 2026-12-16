import Foundation

/// The kind of text a field expects. Mirrors `UIKeyboardType`.
public enum FieldKeyboardType: Hashable, Sendable {
    case `default`
    case asciiCapable
    case numbersAndPunctuation
    case url
    case numberPad
    case phonePad
    case namePhonePad
    case emailAddress
    case decimalPad
    case twitter
    case webSearch
    case asciiCapableNumberPad
}

/// Mirrors `UITextAutocorrectionType`.
public enum FieldAutocorrection: Hashable, Sendable {
    case `default`, yes, no
}

/// Mirrors `UITextAutocapitalizationType`.
public enum FieldAutocapitalisation: Hashable, Sendable {
    case none, words, sentences, allCharacters
}

/// Mirrors `UIReturnKeyType`.
public enum FieldReturnKey: Hashable, Sendable {
    case `default`, go, google, join, next, route, search, send, yahoo, done, emergencyCall, `continue`
}

/// The kinds of `UITextContentType` the keyboard treats specially. Everything else is `other`.
public enum FieldContentType: Hashable, Sendable {
    case password
    case newPassword
    case username
    case oneTimeCode
    case creditCardNumber
    case creditCardSecurityCode
    case creditCardExpiration
    case creditCardExpirationMonth
    case creditCardExpirationYear
    case creditCardName
    case creditCardGivenName
    case creditCardMiddleName
    case creditCardFamilyName
    case creditCardType
    case emailAddress
    case url
    case other

    /// Passwords, user names, one-time codes and payment card details.
    public var isSensitive: Bool {
        switch self {
        case .password, .newPassword, .username, .oneTimeCode,
             .creditCardNumber, .creditCardSecurityCode, .creditCardExpiration, .creditCardExpirationMonth,
             .creditCardExpirationYear, .creditCardName, .creditCardGivenName, .creditCardMiddleName,
             .creditCardFamilyName, .creditCardType:
            true
        case .emailAddress, .url, .other:
            false
        }
    }
}

/// What the text field asks of the keyboard.
public struct TextFieldTraits: Hashable, Sendable {
    public var keyboardType: FieldKeyboardType
    public var autocorrection: FieldAutocorrection
    public var autocapitalisation: FieldAutocapitalisation
    public var returnKey: FieldReturnKey
    /// The field's content type, if it gives one.
    public var contentType: FieldContentType?
    /// The field hides what is typed (a password field).
    public var isSecureEntry: Bool

    public init(
        keyboardType: FieldKeyboardType = .default,
        autocorrection: FieldAutocorrection = .default,
        autocapitalisation: FieldAutocapitalisation = .sentences,
        returnKey: FieldReturnKey = .default,
        contentType: FieldContentType? = nil,
        isSecureEntry: Bool = false
    ) {
        self.keyboardType = keyboardType
        self.autocorrection = autocorrection
        self.autocapitalisation = autocapitalisation
        self.returnKey = returnKey
        self.contentType = contentType
        self.isSecureEntry = isSecureEntry
    }

    /// A password, user name, one-time code or payment card field. Typed exactly as tapped,
    /// with no suggestions from what the keyboard has learned, and nothing typed is remembered.
    public var isSensitive: Bool {
        isSecureEntry || (contentType?.isSensitive ?? false)
    }

    /// URL, email and web-search fields: no autocorrect, auto-space or auto-capitals.
    public var isAddressField: Bool {
        switch keyboardType {
        case .url, .emailAddress, .webSearch: true
        default: false
        }
    }

    /// Text is typed exactly as tapped: an address field, a sensitive field, or one with
    /// autocorrection off.
    public var isLiteral: Bool {
        isAddressField || isSensitive || autocorrection == .no
    }

    /// Words typed here are never learned: literal fields (addresses, web searches, passwords,
    /// user names, codes, card details, autocorrect off), email and web address content types,
    /// and name and phone pads.
    public var allowsLearning: Bool {
        if isLiteral { return false }
        switch contentType {
        case .emailAddress, .url: return false
        default: break
        }
        switch keyboardType {
        case .namePhonePad, .phonePad: return false
        default: return true
        }
    }
}

/// The text the keyboard is editing. Mirrors the parts of `UITextDocumentProxy` the typing
/// engine needs. The extension adapts the real proxy; tests use `InMemoryTextDocument`.
///
/// The context strings can be nil or cut short by the host app. Offsets in
/// `adjustTextPosition(byCharacterOffset:)` are UTF-16 code units, as UIKit uses them.
@MainActor
public protocol TextDocument: AnyObject {
    var documentContextBeforeInput: String? { get }
    var documentContextAfterInput: String? { get }
    var selectedText: String? { get }
    var traits: TextFieldTraits { get }
    /// The host's identifier for the document (the field) being edited, if it gives one. It
    /// changes when the host moves to another field.
    var documentIdentifier: UUID? { get }
    /// Whether the field has any text at all, even where the host shares no context.
    var hasText: Bool { get }
    func insertText(_ text: String)
    /// Deletes one character (a whole emoji or combined character) before the cursor.
    func deleteBackward()
    func adjustTextPosition(byCharacterOffset offset: Int)
}

/// A text document held in memory, for tests and previews.
@MainActor
public final class InMemoryTextDocument: TextDocument {
    /// Text before the cursor.
    public private(set) var before: String
    /// Text after the cursor.
    public private(set) var after: String
    public var traits: TextFieldTraits
    /// Stays the same unless a test sets another, as a host moving to another field would.
    public var documentIdentifier: UUID? = UUID()
    /// Simulates a host that only shares this many characters of context. Nil shares everything.
    public var contextLimit: Int?
    /// Simulates a host that shares no context at all.
    public var hidesContext = false
    public var selectedText: String? { nil }
    public var hasText: Bool { !before.isEmpty || !after.isEmpty }

    public init(_ text: String = "", traits: TextFieldTraits = TextFieldTraits()) {
        self.before = text
        self.after = ""
        self.traits = traits
    }

    /// The whole text.
    public var text: String { before + after }

    public var documentContextBeforeInput: String? {
        if hidesContext { return nil }
        guard let contextLimit else { return before }
        return String(before.suffix(contextLimit))
    }

    public var documentContextAfterInput: String? {
        if hidesContext { return nil }
        guard let contextLimit else { return after }
        return String(after.prefix(contextLimit))
    }

    public func insertText(_ text: String) {
        before += text
    }

    public func deleteBackward() {
        if !before.isEmpty { before.removeLast() }
    }

    public func adjustTextPosition(byCharacterOffset offset: Int) {
        var remaining = abs(offset)
        if offset < 0 {
            while remaining > 0, let last = before.last {
                remaining -= last.utf16.count
                before.removeLast()
                after.insert(last, at: after.startIndex)
            }
        } else {
            while remaining > 0, let first = after.first {
                remaining -= first.utf16.count
                after.removeFirst()
                before.append(first)
            }
        }
    }

    /// Moves the cursor to an absolute position in characters, as a user tapping in the text would.
    public func setCursor(characterIndex: Int) {
        let all = text
        let index = all.index(all.startIndex, offsetBy: max(0, min(characterIndex, all.count)))
        before = String(all[..<index])
        after = String(all[index...])
    }

    /// Replaces the whole text, as another input method or the app might.
    public func replaceAll(with text: String) {
        before = text
        after = ""
    }
}
