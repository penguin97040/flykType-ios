import KeyboardCore
import SwiftUI
import UIKit

/// A non-interactive picture of the keyboard, drawn with the real key renderer, for the app's
/// colour, font and key settings.
struct KeyboardPreview: View {
    var settings: KeyboardSettings
    var colourScheme: ColorScheme
    /// Taller keyboards are shrunk, keeping their proportions, to fit this height.
    var maximumHeight: CGFloat?
    /// The screen's height, once the preview is on screen; used for the same height cap as the
    /// real keyboard.
    @State private var screenHeight: CGFloat?

    init(settings: KeyboardSettings, colourScheme: ColorScheme, maximumHeight: CGFloat? = nil) {
        self.settings = settings
        self.colourScheme = colourScheme
        self.maximumHeight = maximumHeight
    }

    var body: some View {
        let height = KeyboardController.preferredHeight(for: settings, screenHeight: screenHeight)
        let scale = maximumHeight.map { min(1, $0 / height) } ?? 1
        GeometryReader { proxy in
            KeyboardPreviewRepresentable(settings: settings, isDark: isDark, screenHeight: $screenHeight)
                .frame(width: proxy.size.width, height: height)
                .scaleEffect(scale, anchor: .top)
                .frame(width: proxy.size.width, height: height * scale, alignment: .top)
        }
        .frame(height: height * scale)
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
    @Binding var screenHeight: CGFloat?

    func makeUIView(context: Context) -> KeyboardPreviewView {
        let view = KeyboardPreviewView()
        view.onScreenHeight = { height in
            if screenHeight != height { screenHeight = height }
        }
        return view
    }

    func updateUIView(_ view: KeyboardPreviewView, context: Context) {
        view.update(settings: settings, isDark: isDark, screenHeight: screenHeight)
    }
}

/// The strip and keys of the real keyboard with a sample word in progress.
final class KeyboardPreviewView: UIView {
    private let strip = SuggestionStripView()
    private let keyArea = KeyAreaView()
    private var current: (KeyboardSettings, Bool, CGFloat?)?
    /// Reports the height of the screen the preview is shown on.
    var onScreenHeight: ((CGFloat) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        keyArea.isStatic = true
        keyArea.animatesEffects = false
        strip.animates = false
        clipsToBounds = true
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        addSubview(keyArea)
        addSubview(strip)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let height = KeyboardController.screenHeight(of: self, landscape: false) {
            // Reported after this update pass, as SwiftUI state can't change during one.
            DispatchQueue.main.async { [weak self] in self?.onScreenHeight?(height) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let stripHeight = KeyboardMetrics.stripHeight(landscape: false)
        let correctionHeight = KeyboardMetrics.correctionRowHeight(landscape: false)
        strip.correctionRowHeight = correctionHeight
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width, height: stripHeight + correctionHeight)
        keyArea.frame = CGRect(x: 0, y: stripHeight, width: bounds.width, height: bounds.height - stripHeight)
    }

    func update(settings: KeyboardSettings, isDark: Bool, screenHeight: CGFloat?) {
        if let current, current.0 == settings, current.1 == isDark, current.2 == screenHeight { return }
        current = (settings, isDark, screenHeight)
        var style = KeyboardStyle(settings: settings, isDark: isDark)
        backgroundColor = style.board
        let language = settings.currentLanguage
        var state = TypingState()
        state.language = language
        state.suggestions = language == .ruRU ? ["првет", "привет", "приват"] : ["helo", "hello", "help", "held"]
        state.predictions = language == .ruRU ? ["привет", "приветствую", "приветик"] : ["hello", "help", "helping"]
        state.selectedIndex = 1
        state.suggestionKind = .word
        let layout = LayoutProvider.layout(for: language, page: .letters, options: LayoutOptions(showNumberRow: settings.showNumberRow))
        style.keyScale = KeyboardMetrics.effectiveKeyScale(
            settings.keyScale, rows: layout.rows.count, landscape: false, style: settings.keyStyle, screenHeight: screenHeight
        )
        keyArea.setLayout(layout, metrics: KeyboardMetrics.layoutMetrics(landscape: false, style: settings.keyStyle))
        keyArea.apply(state: state, style: style)
        strip.apply(state: state, style: style)
    }
}
