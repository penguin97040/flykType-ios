import SwiftUI
import KeyboardCore

/// A non-interactive picture of the keyboard, drawn with the real key renderer,
/// for the app's colour and font settings. Placeholder until the renderer lands.
struct KeyboardPreview: View {
    var settings: KeyboardSettings
    var colourScheme: ColorScheme

    init(settings: KeyboardSettings, colourScheme: ColorScheme) {
        self.settings = settings
        self.colourScheme = colourScheme
    }

    var body: some View {
        Rectangle().fill(.gray.opacity(0.3)).frame(height: 260)
    }
}
