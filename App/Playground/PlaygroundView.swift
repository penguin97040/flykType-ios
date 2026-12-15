import KeyboardCore
import SwiftUI
import UIKit

/// A text area inside the app that uses the flykType keyboard directly, so it can be tried
/// without turning the keyboard on in Settings.
///
/// Launch arguments, for testing and screenshots (read from `UserDefaults`):
/// - `-flykPlayground YES`: the app opens straight to this screen (routed by the app).
/// - `-flykPlaygroundText "<text>"`: starts with this text.
/// - `-flykEmojiPanel YES`: opens the emoji panel.
/// - `-flykSampleQuickInserts YES`: shows made-up quick inserts (not saved to settings).
/// - `-flykQuickInsertStrip YES`: starts with the strip showing quick inserts.
struct PlaygroundView: View {
    /// `UserDefaults` keys set by launch arguments.
    static let launchKey = "flykPlayground"
    static let textKey = "flykPlaygroundText"
    static let emojiPanelKey = "flykEmojiPanel"
    static let sampleQuickInsertsKey = "flykSampleQuickInserts"
    static let quickInsertStripKey = "flykQuickInsertStrip"

    /// Obviously fake values, for screenshots.
    static let sampleQuickInserts = [
        QuickInsert(label: "Email", text: "someone@example.co.nz"),
        QuickInsert(label: "Mobile", text: "021 000 0000"),
        QuickInsert(label: "Address", text: "1 Example Street, Te Aro, Wellington 6011"),
    ]

    /// True when the app was launched with `-flykPlayground YES`.
    static var isRequestedAtLaunch: Bool { UserDefaults.standard.bool(forKey: launchKey) }

    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tap roughly, swipe right for a space, left to delete a word, and down or up to change it.")
                .font(.custom(KeyboardFont.geistSans.postScriptName(weight: .regular), size: 15, relativeTo: .subheadline))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
            PlaygroundTextView(
                initialText: UserDefaults.standard.string(forKey: Self.textKey) ?? "",
                opensEmojiPanel: UserDefaults.standard.bool(forKey: Self.emojiPanelKey),
                quickInserts: UserDefaults.standard.bool(forKey: Self.sampleQuickInsertsKey) ? Self.sampleQuickInserts : nil,
                opensQuickInserts: UserDefaults.standard.bool(forKey: Self.quickInsertStripKey)
            )
            .padding(.horizontal, 14)
        }
        .padding(.top, 8)
        .navigationTitle("Playground")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A `UITextView` whose keyboard is the real flykType keyboard.
private struct PlaygroundTextView: UIViewRepresentable {
    var initialText: String
    var opensEmojiPanel: Bool
    var quickInserts: [QuickInsert]?
    var opensQuickInserts: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.text = initialText
        textView.font = UIFont(name: KeyboardFont.geistSans.postScriptName(weight: .regular), size: 19) ?? .preferredFont(forTextStyle: .body)
        textView.backgroundColor = .secondarySystemBackground
        textView.layer.cornerRadius = 12
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        textView.delegate = context.coordinator
        context.coordinator.attach(to: textView)
        context.coordinator.controller?.quickInsertsOverride = quickInserts
        let opensEmojiPanel = opensEmojiPanel
        let opensQuickInserts = opensQuickInserts
        DispatchQueue.main.async {
            textView.becomeFirstResponder()
            if opensEmojiPanel { context.coordinator.controller?.setEmojiPanel(visible: true) }
            if opensQuickInserts { context.coordinator.controller?.showQuickInserts() }
        }
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {}

    static func dismantleUIView(_ uiView: UITextView, coordinator: Coordinator) {
        coordinator.controller?.keyboardWillDisappear()
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, KeyboardHost {
        private(set) var controller: KeyboardController?
        private var document: TextViewDocument?
        private weak var textView: UITextView?
        private var styleObservation: (any UITraitChangeRegistration)?

        func attach(to textView: UITextView) {
            self.textView = textView
            let document = TextViewDocument(textView: textView)
            let controller = KeyboardController(document: document, host: self)
            self.document = document
            self.controller = controller
            textView.inputView = controller.inputView
            styleObservation = textView.registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitVerticalSizeClass.self]) { [weak self] (_: UITextView, _) in
                self?.controller?.environmentDidChange()
                self?.controller?.documentDidChange()
            }
        }

        // MARK: KeyboardHost

        var needsInputModeSwitchKey: Bool { false }
        var hasFullAccess: Bool { true }
        var hostPrefersDarkKeyboard: Bool { textView?.traitCollection.userInterfaceStyle == .dark }
        func handleInputModeList(from view: UIView, with event: UIEvent) {}

        // MARK: UITextViewDelegate

        func textViewDidBeginEditing(_ textView: UITextView) {
            controller?.keyboardWillAppear()
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            controller?.keyboardWillDisappear()
        }

        func textViewDidChange(_ textView: UITextView) {
            if document?.isEditing == false { controller?.documentDidChange() }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            if document?.isEditing == false { controller?.documentDidChange() }
        }
    }
}
