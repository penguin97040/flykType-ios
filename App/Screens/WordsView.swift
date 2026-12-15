import SwiftUI
import KeyboardCore

struct WordsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var words: WordsModel?
    @State private var search = ""
    @State private var newWord = ""
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Group {
                if let words { content(words) } else { Color.clear }
            }
            .navigationTitle("Words")
        }
        .task {
            if words == nil {
                words = WordsModel(folder: model.dictionaryFolder, language: model.settings.enabledLanguages.first ?? .enNZ)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { words?.reload() }
        }
    }

    private func matches(_ item: UserDictionary.Item) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || item.word.localizedCaseInsensitiveContains(q)
    }

    @ViewBuilder private func content(_ words: WordsModel) -> some View {
        let added = words.added.filter(matches)
        let learned = words.learned.filter(matches)
        let blocked = words.blocked.filter(matches)
        let isEmpty = words.added.isEmpty && words.learned.isEmpty && words.blocked.isEmpty
        List {
            Section {
                Picker("Language", selection: Binding(get: { words.language }, set: { words.language = $0; words.reload() })) {
                    ForEach(KeyboardLanguage.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            if let problem = words.problem {
                Section {
                    Label(Self.message(for: problem), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                HStack {
                    TextField("New word", text: $newWord)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { addWord(words) }
                    Button("Add word") { addWord(words) }
                        .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            if isEmpty {
                Section {
                    Text("No words yet. Swipe up on a word you've typed to add it, or add one here.")
                        .foregroundStyle(.secondary)
                }
            } else if added.isEmpty && learned.isEmpty && blocked.isEmpty {
                Section { Text("No words match your search.").foregroundStyle(.secondary) }
            }

            if !added.isEmpty {
                Section {
                    ForEach(added) { item in
                        Text(item.word)
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) { words.forget(item) }
                                Button("Block") { words.block(item) }.tint(.orange)
                            }
                    }
                } header: { SectionTitle("Added by you") }
            }

            if !learned.isEmpty {
                Section {
                    ForEach(learned) { item in
                        LabeledContent(item.word) {
                            Text(item.info.uses == 1 ? "Used once" : "Used \(item.info.uses) times")
                                .font(.geist(.secondary))
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) { words.forget(item) }
                            Button("Block") { words.block(item) }.tint(.orange)
                        }
                    }
                } header: { SectionTitle("Learned from use") }
            }

            if !blocked.isEmpty {
                Section {
                    ForEach(blocked) { item in
                        Text(item.word)
                            .swipeActions(edge: .trailing) {
                                Button("Unblock") { words.unblock(item) }.tint(.accentColor)
                            }
                    }
                } header: { SectionTitle("Blocked") } footer: {
                    Text("Blocked words are never suggested.")
                }
            }

            if !words.learned.isEmpty {
                Section {
                    Button("Delete all learned words", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Words you added or blocked stay.")
                }
            }
        }
        .searchable(text: $search, prompt: "Search words")
        .refreshable { words.reload() }
        .confirmationDialog("Delete all learned words?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete all learned words", role: .destructive) { words.deleteLearned() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Words you added or blocked stay. This can't be undone.")
        }
    }

    private func addWord(_ words: WordsModel) {
        words.add(newWord)
        newWord = ""
    }

    static func message(for problem: UserDictionary.FileProblem) -> String {
        switch problem {
        case .unreadable:
            "The word list for this language can't be read, so changes here aren't being saved. Your words on file are left as they are."
        case .newerVersion:
            "The word list was saved by a newer version of flykType. Update the app to change it; nothing here is being saved."
        }
    }
}
