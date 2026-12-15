import SwiftUI
import UIKit

enum SetUpRoute: Hashable {
    case playground, acknowledgements
}

struct SetUpView: View {
    @State private var path: [SetUpRoute] = UserDefaults.standard.bool(forKey: "flykPlayground") ? [.playground] : []
    @Environment(\.openURL) private var openURL

    private let steps = [
        "Open Settings, then go to General, then Keyboard, then Keyboards.",
        "Tap Add New Keyboard and choose flykType.",
        "Tap flykType in the list and turn on Allow Full Access.",
    ]

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text("\(index + 1)")
                                .font(.geist(.secondary, weight: .semiBold))
                                .monospacedDigit()
                                .foregroundStyle(.tint)
                                .frame(width: 18, alignment: .trailing)
                            Text(step)
                        }
                    }
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } header: {
                    SectionTitle("Turn the keyboard on")
                } footer: {
                    Text("Then switch to flykType with the globe key whenever you are typing.")
                }

                Section {
                    Text("Full Access lets flykType use haptic feedback and share the words it learns, and your settings, between this app and the keyboard.")
                    Text("flykType makes no network requests and collects nothing. Everything stays on your iPhone.")
                        .foregroundStyle(.secondary)
                } header: {
                    SectionTitle("About Full Access")
                }

                Section {
                    NavigationLink("Practise typing", value: SetUpRoute.playground)
                } footer: {
                    Text("Try the keyboard here, even before you have turned it on in Settings.")
                }

                Section {
                    ForEach(Gesture.all) { gesture in
                        GestureRow(gesture: gesture)
                    }
                } header: {
                    SectionTitle("Gestures")
                } footer: {
                    Text("Swipe anywhere over the letter keys.")
                }

                Section {
                    NavigationLink("Acknowledgements", value: SetUpRoute.acknowledgements)
                } header: {
                    SectionTitle("About")
                }
            }
            .navigationTitle("Set up")
            .navigationDestination(for: SetUpRoute.self) { route in
                switch route {
                case .playground: PlaygroundView()
                case .acknowledgements: AcknowledgementsView()
                }
            }
        }
    }
}

struct Gesture: Identifiable {
    let id: String
    let symbol: String
    let name: String
    let detail: String

    static let all: [Gesture] = [
        Gesture(id: "right", symbol: "arrow.right", name: "Swipe right", detail: "Accepts the suggestion and adds a space."),
        Gesture(id: "left", symbol: "arrow.left", name: "Swipe left", detail: "Deletes a word. Keep swiping to delete more."),
        Gesture(id: "down", symbol: "arrow.down", name: "Swipe down", detail: "Shows the next suggestion."),
        Gesture(id: "up", symbol: "arrow.up", name: "Swipe up", detail: "Goes back to the previous suggestion."),
        Gesture(id: "dict", symbol: "text.badge.plus", name: "Swipe up on the word you typed", detail: "Adds it to your dictionary, or removes it if you added it before."),
        Gesture(id: "lang", symbol: "arrow.left.arrow.right", name: "Quick swipe on space", detail: "Changes language."),
        Gesture(id: "cursor", symbol: "arrow.left.and.right", name: "Hold space and drag", detail: "Moves the cursor."),
        Gesture(id: "hold", symbol: "hand.tap", name: "Long-press a key", detail: "Shows accents and other characters."),
        Gesture(id: "double", symbol: "circle.circle", name: "Double-tap space", detail: "Types a full stop and a space."),
    ]
}

private struct GestureRow: View {
    let gesture: Gesture

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: gesture.symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: 28, height: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(gesture.name).font(.geist(.body, weight: .medium))
                Text(gesture.detail)
                    .font(.geist(.secondary))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A section heading in sentence case.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.geist(.secondary, weight: .medium))
            .textCase(nil)
    }
}
