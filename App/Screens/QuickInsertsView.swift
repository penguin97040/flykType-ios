import SwiftUI
import KeyboardCore

/// A starting label for a quick insert, with the keyboard that suits what it holds.
private enum QuickInsertKind: String, CaseIterable, Identifiable {
    case email = "Email", mobile = "Mobile", address = "Address", website = "Website"

    var id: String { rawValue }

    var keyboardType: UIKeyboardType {
        switch self {
        case .email: .emailAddress
        case .mobile: .phonePad
        case .address: .default
        case .website: .URL
        }
    }

    var contentType: UITextContentType {
        switch self {
        case .email: .emailAddress
        case .mobile: .telephoneNumber
        case .address: .fullStreetAddress
        case .website: .URL
        }
    }
}

struct QuickInsertsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: QuickInsertDraft?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        @Bindable var model = model
        List {
            if model.settings.quickInserts.isEmpty {
                Section {
                    Text("No quick inserts yet. Add your email address, phone number or anything else you type often.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(model.settings.quickInserts) { item in
                        Button { editing = QuickInsertDraft(item) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.label).foregroundStyle(.primary)
                                Text(item.text)
                                    .font(.geist(.secondary))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { model.settings.quickInserts.remove(atOffsets: $0) }
                    .onMove { model.settings.quickInserts.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            Section {
                Button("Add quick insert") { editing = QuickInsertDraft() }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Swipe sideways on the suggestion bar to type these in one tap. They're kept in this iPhone's Keychain.")
                    if model.quickInsertsInSettingsFile {
                        Text("Quick inserts are saved in the settings file because the Keychain isn't available.")
                    }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .navigationTitle("Quick inserts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model.settings.quickInserts.count > 1 { EditButton() }
        }
        .sheet(item: $editing) { draft in
            QuickInsertEditor(draft: draft) { saved in
                if let index = model.settings.quickInserts.firstIndex(where: { $0.id == saved.id }) {
                    model.settings.quickInserts[index] = saved
                } else {
                    model.settings.quickInserts.append(saved)
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

struct QuickInsertDraft: Identifiable {
    var id = UUID()
    var label = ""
    var text = ""

    init() {}
    init(_ item: QuickInsert) { id = item.id; label = item.label; text = item.text }
}

private struct QuickInsertEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: QuickInsertDraft
    @State private var kind: QuickInsertKind?
    @FocusState private var focus: Field?
    let onSave: (QuickInsert) -> Void

    private enum Field { case label, text }

    init(draft: QuickInsertDraft, onSave: @escaping (QuickInsert) -> Void) {
        _draft = State(initialValue: draft)
        _kind = State(initialValue: QuickInsertKind(rawValue: draft.label))
        self.onSave = onSave
    }

    private var canSave: Bool {
        !draft.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(QuickInsertKind.allCases) { option in
                                Button(option.rawValue) {
                                    kind = option
                                    draft.label = option.rawValue
                                    focus = .text
                                }
                                .buttonStyle(.bordered)
                                .tint(kind == option ? .accentColor : .secondary)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: { SectionTitle("Start from") }

                Section {
                    TextField("Label", text: $draft.label)
                        .focused($focus, equals: .label)
                        .onChange(of: draft.label) { _, new in
                            if kind?.rawValue != new { kind = QuickInsertKind(rawValue: new) }
                        }
                } header: { SectionTitle("Label") } footer: {
                    Text("Shown on the suggestion bar.")
                }

                Section {
                    TextEditor(text: $draft.text)
                        .frame(minHeight: 96)
                        .focused($focus, equals: .text)
                        .keyboardType(kind?.keyboardType ?? .default)
                        .textContentType(kind?.contentType)
                        .textInputAutocapitalization(kind == .address || kind == nil ? .sentences : .never)
                        .autocorrectionDisabled(kind != nil && kind != .address)
                        .scrollContentBackground(.hidden)
                } header: { SectionTitle("Text") } footer: {
                    Text("Typed exactly as written here.")
                }
            }
            .navigationTitle(draft.label.isEmpty ? "New quick insert" : "Quick insert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(QuickInsert(id: draft.id,
                                           label: draft.label.trimmingCharacters(in: .whitespacesAndNewlines),
                                           text: draft.text.trimmingCharacters(in: .whitespacesAndNewlines)))
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }
}
