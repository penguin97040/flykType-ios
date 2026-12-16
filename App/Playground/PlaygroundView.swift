import KeyboardCore
import SwiftUI
import UIKit

/// The Practise tab: a text area inside the app that uses the flykType keyboard directly, so it
/// can be tried without turning the keyboard on in Settings. The keyboard comes up whenever the
/// tab is shown, and a button in the navigation bar hides it (it covers the tab bar).
///
/// Launch arguments, for testing and screenshots (read through `LaunchArguments`, so Debug
/// builds only):
/// - `-flykPlayground YES`: the app opens on this tab (as does `-flykTab practise`).
/// - `-flykPlaygroundText "<text>"`: starts with this text.
/// - `-flykEmojiPanel YES`: opens the emoji panel.
/// - `-flykSampleQuickInserts YES`: shows made-up quick inserts (not saved to settings).
/// - `-flykQuickInsertStrip YES`: starts with the strip showing quick inserts.
/// - `-flykPlaygroundTaps "<letters>"`: taps these letters' key centres once the keyboard is up,
///   so there's a word in progress and suggestions showing. Each `>` swipes down once, and each
///   space types a space (committing the word, so its corrections show).
/// - `-flykKeyScale <0.85…1.4>`, `-flykKeyStyle separate|joined|outlineFree`,
///   `-flykLanguage en-NZ|ru-RU` and `-flykTheme <theme id>` (such as `kowhai`): change the keys
///   here and in the app without saving anything.
struct PlaygroundView: View {
    /// `UserDefaults` keys set by launch arguments.
    static let launchKey = "flykPlayground"
    static let textKey = "flykPlaygroundText"
    static let emojiPanelKey = "flykEmojiPanel"
    static let sampleQuickInsertsKey = "flykSampleQuickInserts"
    static let quickInsertStripKey = "flykQuickInsertStrip"
    static let tapsKey = "flykPlaygroundTaps"
    static let keyScaleKey = "flykKeyScale"
    static let keyStyleKey = "flykKeyStyle"
    static let languageKey = "flykLanguage"
    static let themeKey = "flykTheme"

    /// True when a launch argument overrides the key size, style, language or theme.
    static var hasAppearanceOverrides: Bool {
        [keyScaleKey, keyStyleKey, languageKey, themeKey].contains(where: LaunchArguments.isSet)
    }

    /// Applies `-flykKeyScale`, `-flykKeyStyle`, `-flykLanguage` and `-flykTheme`, if given.
    /// Never saved.
    static func applyAppearanceOverrides(to settings: inout KeyboardSettings) {
        if let scale = LaunchArguments.double(keyScaleKey) { settings.keyScale = scale }
        if let raw = LaunchArguments.string(keyStyleKey), let style = KeyStyle(rawValue: raw) { settings.keyStyle = style }
        if let raw = LaunchArguments.string(languageKey), let language = KeyboardLanguage(rawValue: raw) {
            settings.currentLanguage = language
            if !settings.enabledLanguages.contains(language) { settings.enabledLanguages.append(language) }
        }
        if let id = LaunchArguments.string(themeKey), KeyboardTheme.presets.contains(where: { $0.id == id }) {
            settings.themeID = id
        }
    }

    /// Obviously fake values, for screenshots.
    static let sampleQuickInserts = [
        QuickInsert(label: "Email", text: "someone@example.co.nz"),
        QuickInsert(label: "Mobile", text: "021 000 0000"),
        QuickInsert(label: "Address", text: "1 Example Street, Te Aro, Wellington 6011"),
    ]

    /// True when the app was launched with `-flykPlayground YES`.
    static var isRequestedAtLaunch: Bool { LaunchArguments.bool(launchKey) }

    /// True while the Practise tab is the one showing.
    var isActive: Bool
    /// Whether the keyboard should be up. Set again each time the tab is shown.
    @State private var wantsKeyboard = true

    init(isActive: Bool = true) {
        self.isActive = isActive
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tap roughly, swipe right for a space, left to delete a word, and down or up to change it.")
                .font(.custom(KeyboardFont.geistSans.postScriptName(weight: .regular), size: 15, relativeTo: .subheadline))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
            PlaygroundTextView(
                initialText: LaunchArguments.string(Self.textKey) ?? "",
                opensEmojiPanel: LaunchArguments.bool(Self.emojiPanelKey),
                quickInserts: LaunchArguments.bool(Self.sampleQuickInsertsKey) ? Self.sampleQuickInserts : nil,
                opensQuickInserts: LaunchArguments.bool(Self.quickInsertStripKey),
                sampleTaps: LaunchArguments.string(Self.tapsKey) ?? "",
                showsKeyboard: isActive && wantsKeyboard,
                wantsKeyboard: $wantsKeyboard
            )
            .padding(.horizontal, 14)
        }
        .padding(.top, 8)
        .navigationTitle("Practise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    wantsKeyboard.toggle()
                } label: {
                    Image(systemName: wantsKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                }
                .accessibilityLabel(wantsKeyboard ? "Hide keyboard" : "Show keyboard")
            }
        }
        .onChange(of: isActive) { if isActive { wantsKeyboard = true } }
    }
}

/// A `UITextView` whose keyboard is the real flykType keyboard.
private struct PlaygroundTextView: UIViewRepresentable {
    var initialText: String
    var opensEmojiPanel: Bool
    var quickInserts: [QuickInsert]?
    var opensQuickInserts: Bool
    var sampleTaps: String
    /// Brings the keyboard up, or puts it away.
    var showsKeyboard: Bool
    /// Kept in step when the text view starts or stops editing on its own (a tap on it).
    @Binding var wantsKeyboard: Bool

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
        if PlaygroundView.hasAppearanceOverrides {
            context.coordinator.controller?.settingsAdjustment = { PlaygroundView.applyAppearanceOverrides(to: &$0) }
        }
        let opensEmojiPanel = opensEmojiPanel
        let opensQuickInserts = opensQuickInserts
        let sampleTaps = sampleTaps
        let showsKeyboard = showsKeyboard
        context.coordinator.showsKeyboard = showsKeyboard
        DispatchQueue.main.async {
            if showsKeyboard { textView.becomeFirstResponder() }
            if opensEmojiPanel { context.coordinator.controller?.setEmojiPanel(visible: true) }
            if opensQuickInserts { context.coordinator.controller?.showQuickInserts() }
        }
        if !sampleTaps.isEmpty {
            // After the keyboard has been laid out, so the taps land on real key frames.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                context.coordinator.controller?.tapKeyCentres(for: sampleTaps)
            }
        }
        return textView
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        let wantsKeyboard = $wantsKeyboard
        context.coordinator.onEditingChange = { editing in
            if wantsKeyboard.wrappedValue != editing { wantsKeyboard.wrappedValue = editing }
        }
        guard showsKeyboard != context.coordinator.showsKeyboard else { return }
        context.coordinator.showsKeyboard = showsKeyboard
        let shows = showsKeyboard
        // After this update pass, as the editing callbacks change SwiftUI state.
        DispatchQueue.main.async {
            if shows, !uiView.isFirstResponder {
                uiView.becomeFirstResponder()
            } else if !shows, uiView.isFirstResponder {
                uiView.resignFirstResponder()
            }
        }
    }

    static func dismantleUIView(_ uiView: UITextView, coordinator: Coordinator) {
        coordinator.controller?.keyboardWillDisappear()
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate, KeyboardHost {
        private(set) var controller: KeyboardController?
        private var document: TextViewDocument?
        private weak var textView: UITextView?
        private var styleObservation: (any UITraitChangeRegistration)?
        /// What the view last asked for, so each change is acted on once.
        var showsKeyboard = true
        var onEditingChange: ((Bool) -> Void)?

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
            if showsKeyboard == false { showsKeyboard = true }
            onEditingChange?(true)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            controller?.keyboardWillDisappear()
            // Only a hide the user asked for counts; leaving the tab also ends editing.
            if textView.window != nil {
                showsKeyboard = false
                onEditingChange?(false)
            }
        }

        func textViewDidChange(_ textView: UITextView) {
            if document?.isEditing == false { controller?.documentDidChange() }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            if document?.isEditing == false { controller?.documentDidChange() }
        }
    }
}
