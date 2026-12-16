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

                keys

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
            KeyboardPreview(settings: model.settings, colourScheme: scheme, maximumHeight: Self.previewMaximumHeight)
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

    /// Larger keyboards are shown shrunk to this height, so the settings below keep their room.
    static let previewMaximumHeight: CGFloat = 270

    // MARK: Keys

    private var keyScalePercent: Int { Int((model.settings.keyScale * 100).rounded()) }
    private var keySizePreset: KeySizePreset? { KeySizePreset.matching(model.settings.keyScale) }

    private var keys: some View {
        @Bindable var model = model
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Key size")
                    Spacer()
                    Text(keySizePreset == nil ? "Custom · \(keyScalePercent)%" : "\(keyScalePercent)%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    ForEach(KeySizePreset.allCases) { preset in
                        SizeChip(preset: preset, selected: keySizePreset == preset) {
                            model.settings.keyScale = preset.scale
                        }
                    }
                }
                Slider(value: $model.settings.keyScale, in: KeyboardSettings.keyScaleRange, step: 0.05) {
                    Text("Key size")
                } minimumValueLabel: {
                    Image(systemName: "textformat.size.smaller").accessibilityHidden(true)
                } maximumValueLabel: {
                    Image(systemName: "textformat.size.larger").accessibilityHidden(true)
                }
                .accessibilityValue(keySizePreset.map { "\($0.displayName), \(keyScalePercent) percent" } ?? "Custom, \(keyScalePercent) percent")
            }
            .padding(.vertical, 4)
            Picker("Key style", selection: $model.settings.keyStyle) {
                ForEach(KeyStyle.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("Shade alternate rows", isOn: $model.settings.shadeAlternateRows)
        } header: {
            SectionTitle("Keys")
        } footer: {
            Text("Bigger keys make the keyboard taller, never wider. It stops growing before it covers half the screen. Shading every other row keeps the rows apart, even with no outlines.")
        }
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

/// One named key size. All five share the row's width equally.
private struct SizeChip: View {
    let preset: KeySizePreset
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(preset.displayName)
                    .font(.geist(.caption, weight: selected ? .semiBold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("\(Int((preset.scale * 100).rounded()))%")
                    .font(.custom(KeyboardFont.geistSans.postScriptName(weight: .regular), size: 11, relativeTo: .caption2))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 2)
            .background(selected ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(preset.displayName), \(Int((preset.scale * 100).rounded())) percent")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
