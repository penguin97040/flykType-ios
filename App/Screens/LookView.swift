import SwiftUI
import KeyboardCore

struct LookView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var systemScheme
    @State private var previewScheme: ColorScheme?

    private var scheme: ColorScheme { previewScheme ?? systemScheme }
    private var isDark: Bool { scheme == .dark }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    swatches
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } header: {
                    SectionTitle("Theme")
                }

                if model.settings.themeID == "custom" {
                    customColours
                }

                Section {
                    ForEach(KeyboardFont.allCases, id: \.self) { font in
                        Button {
                            model.settings.font = font
                        } label: {
                            HStack {
                                Text(font.displayName)
                                    .font(.keyboardFont(font, size: 17))
                                    .foregroundStyle(.primary)
                                Spacer()
                                if model.settings.font == font {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .accessibilityAddTraits(model.settings.font == font ? .isSelected : [])
                    }
                } header: {
                    SectionTitle("Font")
                }

                Section {
                    Picker("Appearance", selection: $model.settings.appearance) {
                        Text("System").tag(AppearanceMode.system)
                        Text("Light").tag(AppearanceMode.light)
                        Text("Dark").tag(AppearanceMode.dark)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Number row", isOn: $model.settings.showNumberRow)
                } header: {
                    SectionTitle("Keyboard")
                } footer: {
                    Text("System follows your iPhone's light or dark setting.")
                }
            }
            .navigationTitle("Look")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { previewPanel }
        }
    }

    // MARK: Preview

    private var previewPanel: some View {
        VStack(spacing: 10) {
            KeyboardPreview(settings: model.settings, colourScheme: scheme)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Keyboard preview")
            Picker("Preview", selection: Binding(get: { scheme }, set: { previewScheme = $0 })) {
                Text("Light").tag(ColorScheme.light)
                Text("Dark").tag(ColorScheme.dark)
            }
            .pickerStyle(.segmented)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: Swatches

    private var swatches: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(KeyboardTheme.presets) { theme in
                    Button { model.selectPreset(theme) } label: {
                        Swatch(name: theme.name, palette: theme.palette(dark: isDark), selected: model.settings.themeID == theme.id)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.settings.themeID == theme.id ? .isSelected : [])
                }
                Button { model.selectCustom() } label: {
                    Swatch(name: "Custom",
                           palette: (model.settings.customTheme ?? model.settings.theme).palette(dark: isDark),
                           selected: model.settings.themeID == "custom", custom: true)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.settings.themeID == "custom" ? .isSelected : [])
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    // MARK: Custom colours

    @ViewBuilder private var customColours: some View {
        let palette = (model.settings.customTheme ?? model.settings.theme).palette(dark: isDark)
        Section {
            ColorPicker("Board", selection: model.customColour(\.board, dark: isDark), supportsOpacity: false)
            ColorPicker("Keys", selection: model.customColour(\.key, dark: isDark), supportsOpacity: false)
            ColorPicker("Function keys", selection: model.customColour(\.functionKey, dark: isDark), supportsOpacity: false)
            ColorPicker("Text", selection: model.customColour(\.text, dark: isDark), supportsOpacity: false)
            ColorPicker("Accent", selection: model.customColour(\.accent, dark: isDark), supportsOpacity: false)
            ColorPicker("Text on accent", selection: model.customColour(\.onAccent, dark: isDark), supportsOpacity: false)
        } header: {
            SectionTitle(isDark ? "Custom colours, dark" : "Custom colours, light")
        } footer: {
            Text("Light and dark colours are set separately. Use the Light and Dark switch above the keyboard to choose which you are editing.")
        }
        let textRatio = palette.text.contrast(with: palette.key)
        let accentRatio = palette.onAccent.contrast(with: palette.accent)
        if textRatio < 4.5 || accentRatio < 4.5 {
            Section {
                if textRatio < 4.5 {
                    ContrastWarning(message: "Text on keys has a contrast of \(ratio(textRatio)) to 1. Aim for at least 4.5 to 1 so letters stay easy to read.")
                }
                if accentRatio < 4.5 {
                    ContrastWarning(message: "Text on the accent colour has a contrast of \(ratio(accentRatio)) to 1. Aim for at least 4.5 to 1.")
                }
            }
        }
    }

    private func ratio(_ value: Double) -> String { String(format: "%.1f", value) }
}

private struct ContrastWarning: View {
    let message: String
    var body: some View {
        Label {
            Text(message).font(.geist(.secondary))
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// A small picture of a theme: the board, a few keys and the accent.
private struct Swatch: View {
    let name: String
    let palette: KeyboardPalette
    let selected: Bool
    var custom = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(palette.board))
                VStack(spacing: 5) {
                    HStack(spacing: 5) {
                        key(palette.key); key(palette.key); key(palette.key)
                    }
                    HStack(spacing: 5) {
                        key(palette.functionKey)
                        RoundedRectangle(cornerRadius: 3).fill(Color(palette.accent)).frame(width: 26, height: 14)
                    }
                }
                if custom {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(palette.text))
                        .padding(5)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .frame(width: 84, height: 62)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: selected ? 3 : 1)
            }
            Text(name)
                .font(.geist(.caption, weight: selected ? .semiBold : .regular))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .lineLimit(1)
        }
        .frame(width: 88)
    }

    private func key(_ colour: HexColour) -> some View {
        RoundedRectangle(cornerRadius: 3).fill(Color(colour)).frame(width: 18, height: 14)
    }
}
