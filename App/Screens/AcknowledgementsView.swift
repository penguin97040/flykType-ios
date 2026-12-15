import SwiftUI

struct Acknowledgement: Decodable, Identifiable, Hashable {
    let name: String
    let use: String
    let licence: String
    let url: String
    let file: String
    var id: String { file }

    static func load() -> [Acknowledgement] {
        guard let url = Bundle.main.url(forResource: "acknowledgements", withExtension: "json", subdirectory: "Assets/Licences"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Acknowledgement].self, from: data)
        else { return [] }
        return list
    }

    var licenceText: String {
        guard let base = Bundle.main.url(forResource: (file as NSString).deletingPathExtension, withExtension: (file as NSString).pathExtension, subdirectory: "Assets/Licences"),
              let text = try? String(contentsOf: base, encoding: .utf8)
        else { return "The licence text could not be found." }
        return text
    }
}

struct AcknowledgementsView: View {
    private let items = Acknowledgement.load()

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Version", value: version)
            } footer: {
                Text("flykType is an original keyboard. It makes no network requests and uses no third-party code.")
            }
            Section {
                ForEach(items) { item in
                    NavigationLink(value: item) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text(item.licence)
                                .font(.geist(.secondary))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                SectionTitle("Fonts, word lists and emoji data")
            }
        }
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Acknowledgement.self) { LicenceView(item: $0) }
    }
}

private struct LicenceView: View {
    let item: Acknowledgement

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(item.use).font(.geist(.secondary)).foregroundStyle(.secondary)
                if let link = URL(string: item.url) {
                    Link(item.url, destination: link).font(.geist(.secondary))
                }
                Divider()
                Text(item.licenceText)
                    .font(.custom("GeistMono-Regular", size: 12, relativeTo: .footnote))
                    .textSelection(.enabled)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
