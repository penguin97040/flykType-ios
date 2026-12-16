import SwiftUI
import KeyboardCore

enum AppTab: String, Hashable {
    case setup, practise, look, typing, words
}

@main
struct FlykTypeApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        GeistSetup.prepare()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.reloadFromStore() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colourScheme
    @State private var tab: AppTab = Self.launchTab

    /// `-flykTab setup|practise|look|typing|words` picks the starting tab, and `-flykPlayground YES`
    /// opens Practise, for automated screenshots (Debug only).
    private static var launchTab: AppTab {
        if let tab = LaunchArguments.string("flykTab").flatMap(AppTab.init(rawValue:)) { return tab }
        return PlaygroundView.isRequestedAtLaunch ? .practise : .setup
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Set up", systemImage: "checklist", value: AppTab.setup) { SetUpView() }
            Tab("Practise", systemImage: "character.cursor.ibeam", value: AppTab.practise) {
                NavigationStack { PlaygroundView(isActive: tab == .practise) }
            }
            Tab("Look", systemImage: "paintpalette", value: AppTab.look) { LookView() }
            Tab("Typing", systemImage: "keyboard", value: AppTab.typing) { TypingView() }
            Tab("Words", systemImage: "text.book.closed", value: AppTab.words) { WordsView() }
        }
        .font(.geist(.body))
        .tint(model.accent(for: colourScheme))
    }
}
