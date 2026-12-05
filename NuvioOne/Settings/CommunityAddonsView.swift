import SwiftUI

/// One entry of the curated community addon list
/// (Resources/community-addons.json).
struct CommunityAddon: Identifiable, Hashable {
    let id: String
    let name: String
    let description: String
    let manifestURL: String
    let types: [String]
    let tags: [String]

    init?(json: [String: Any]) {
        guard let name = json["name"] as? String,
              let manifestURL = json["manifestURL"] as? String,
              !manifestURL.isEmpty
        else { return nil }
        self.id = (json["id"] as? String) ?? manifestURL
        self.name = name
        self.description = (json["description"] as? String) ?? ""
        self.manifestURL = manifestURL
        self.types = (json["types"] as? [String]) ?? []
        self.tags = (json["tags"] as? [String]) ?? []
    }

    func matches(_ query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        if needle.isEmpty { return true }
        if name.lowercased().contains(needle) || description.lowercased().contains(needle) { return true }
        if types.contains(where: { $0.lowercased().contains(needle) }) { return true }
        return tags.contains(where: { $0.lowercased().contains(needle) })
    }
}

/// Loads the community list: from the Info.plist key COMMUNITY_ADDONS_URL
/// when it is set (same JSON format), else, or when that fails, the copy
/// bundled with the app.
enum CommunityAddonCatalog {
    static func load() async -> [CommunityAddon] {
        if let remote = Bundle.main.object(forInfoDictionaryKey: "COMMUNITY_ADDONS_URL") as? String {
            let trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed), let data = await AddonClient.fetchData(url) {
                let list = parse(data)
                if !list.isEmpty { return list }
            }
        }
        guard let url = Bundle.main.url(forResource: "community-addons", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return parse(data)
    }

    /// `{"addons": [...]}` or a bare array.
    static func parse(_ data: Data) -> [CommunityAddon] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var entries: [[String: Any]] = []
        if let object = json as? [String: Any], let list = object["addons"] as? [[String: Any]] {
            entries = list
        } else if let list = json as? [[String: Any]] {
            entries = list
        }
        return entries.compactMap { CommunityAddon(json: $0) }
    }
}

/// Settings > Addons > Browse community addons: the curated list, searchable,
/// with an Install button that goes through `AddonStore.add(urlString:)`
/// (same validation and errors as pasting the URL).
struct CommunityAddonsView: View {
    @ObservedObject private var store = AddonStore.shared
    @State private var entries: [CommunityAddon] = []
    @State private var loaded = false
    @State private var query = ""
    @State private var installing: Set<String> = []
    @State private var errors: [String: String] = [:]

    private var filtered: [CommunityAddon] {
        entries.filter { $0.matches(query) }
    }

    var body: some View {
        List {
            if !loaded {
                HStack {
                    Spacer()
                    ProgressView().tint(NuvioTheme.textSecondary)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            } else if filtered.isEmpty {
                Text(entries.isEmpty ? "Couldn't load the community addon list." : "No addons match your search.")
                    .foregroundStyle(NuvioTheme.textSecondary)
            } else {
                Section {
                    ForEach(filtered) { entry in
                        row(entry)
                    }
                } footer: {
                    Text("Community addons are run by their authors, not by Homeyo.")
                }
            }
        }
        .foregroundStyle(NuvioTheme.textPrimary)
        .scrollContentBackground(.hidden)
        .background(NuvioTheme.background)
        .tint(NuvioTheme.accent)
        .navigationTitle("Community addons")
        .searchable(text: $query, prompt: "Search addons")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task {
            await store.load()
            if !loaded {
                entries = await CommunityAddonCatalog.load()
                loaded = true
            }
        }
    }

    private func row(_ entry: CommunityAddon) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.name)
                    .font(.headline)
                Spacer()
                installControl(entry)
            }
            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(.footnote)
                    .foregroundStyle(NuvioTheme.textSecondary)
            }
            if !entry.types.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(entry.types, id: \.self) { type in
                            Text(type.capitalized)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(NuvioTheme.textSecondary.opacity(0.18), in: Capsule())
                        }
                    }
                }
            }
            if let error = errors[entry.id] {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(NuvioTheme.error)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func installControl(_ entry: CommunityAddon) -> some View {
        if isInstalled(entry) {
            Text("Installed")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(NuvioTheme.textSecondary)
        } else if installing.contains(entry.id) {
            ProgressView().tint(NuvioTheme.textSecondary)
        } else {
            Button("Install") {
                Task { await install(entry) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    /// Same canonical URL (case-insensitive, as AddonStore.add checks
    /// duplicates) or the same manifest id.
    private func isInstalled(_ entry: CommunityAddon) -> Bool {
        let canonical = AddonStore.canonical(entry.manifestURL)
        let target = (canonical.base + canonical.query).lowercased()
        return store.addons.contains { addon in
            addon.id.lowercased() == target || addon.manifest?.id == entry.id
        }
    }

    private func install(_ entry: CommunityAddon) async {
        installing.insert(entry.id)
        errors[entry.id] = nil
        do {
            try await store.add(urlString: entry.manifestURL)
        } catch {
            errors[entry.id] = error.localizedDescription
        }
        installing.remove(entry.id)
    }
}
