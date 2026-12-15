import KeyboardCore
import SwiftUI
import UIKit

/// A non-interactive picture of the keyboard, drawn with the real key renderer, for the app's
/// colour and font settings.
struct KeyboardPreview: View {
    var settings: KeyboardSettings
    var colourScheme: ColorScheme

    init(settings: KeyboardSettings, colourScheme: ColorScheme) {
        self.settings = settings
        self.colourScheme = colourScheme
    }

    var body: some View {
        KeyboardPreviewRepresentable(settings: settings, isDark: isDark)
            .frame(height: KeyboardController.preferredHeight(for: settings))
            .accessibilityElement()
            .accessibilityLabel("Keyboard preview")
    }

    private var isDark: Bool {
        KeyboardStyle.isDark(settings.appearance, hostIsDark: colourScheme == .dark)
    }
}

private struct KeyboardPreviewRepresentable: UIViewRepresentable {
    var settings: KeyboardSettings
    var isDark: Bool

    func makeUIView(context: Context) -> KeyboardPreviewView { KeyboardPreviewView() }

    func updateUIView(_ view: KeyboardPreviewView, context: Context) {
        view.update(settings: settings, isDark: isDark)
    }
}

/// The strip and keys of the real keyboard with a sample word in progress.
final class KeyboardPreviewView: UIView {
    private let strip = SuggestionStripView()
    private let keyArea = KeyAreaView()
    private var current: (KeyboardSettings, Bool)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        keyArea.isStatic = true
        keyArea.animatesInk = false
        strip.animates = false
        clipsToBounds = true
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        addSubview(strip)
        addSubview(keyArea)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let stripHeight = KeyboardMetrics.stripHeight(landscape: false)
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: stripHeight)
        keyArea.frame = CGRect(x: 0, y: stripHeight, width: bounds.width, height: bounds.height - stripHeight)
    }

    func update(settings: KeyboardSettings, isDark: Bool) {
        if let current, current.0 == settings, current.1 == isDark { return }
        current = (settings, isDark)
        let style = KeyboardStyle(settings: settings, isDark: isDark)
        backgroundColor = style.board
        let language = settings.currentLanguage
        var state = TypingState()
        state.language = language
        state.suggestions = language == .ruRU ? ["првет", "привет", "приват"] : ["helo", "hello", "help", "held"]
        state.selectedIndex = 1
        state.suggestionKind = .word
        let layout = LayoutProvider.layout(for: language, page: .letters, options: LayoutOptions(showNumberRow: settings.showNumberRow))
        keyArea.setLayout(layout, metrics: KeyboardMetrics.layoutMetrics(landscape: false))
        keyArea.apply(state: state, style: style)
        strip.apply(state: state, style: style)
    }
}
