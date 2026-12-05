import SwiftUI

/// Library (the source's LibraryScreen, LOCAL source): Type tabs with
/// counts ("All (N)", "Movie (N)", "Series (N)"), Sort (Added ↓ / Added ↑
/// / Title A-Z / Title Z-A, default Added ↓; titles sort without a leading
/// "The / An / A") and Genre filters, then a poster grid. Long-press a
/// poster to remove it.
struct LibraryView: View {
    enum Sort: String, CaseIterable, Identifiable {
        case addedDesc = "Added ↓", addedAsc = "Added ↑", titleAsc = "Title A-Z", titleDesc = "Title Z-A"
        var id: String { rawValue }
    }

    @ObservedObject private var store = LibraryStore.shared
    @AppStorage("library.sort") private var sortKey = Sort.addedDesc.rawValue
    @State private var typeFilter: String?
    @State private var genreFilter: String?

    private var sort: Sort { Sort(rawValue: sortKey) ?? .addedDesc }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NuvioSpacing.lg) {
                    filters
                    if visible.isEmpty {
                        VStack(alignment: .leading, spacing: NuvioSpacing.sm) {
                            Text("No items to display")
                                .nuvioText(NuvioTextStyle(size: 18, weight: .semibold, lineHeight: 26, tracking: 0))
                                .foregroundStyle(NuvioTheme.textPrimary)
                            Text("Change your filters or start saving your favorites to see them here")
                                .nuvioText(.bodyCompact)
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                        .padding(.top, NuvioSpacing.xl)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 114.3, maximum: 130), spacing: NuvioSpacing.md)],
                                  alignment: .leading, spacing: NuvioSpacing.lg) {
                            ForEach(visible) { item in
                                if let preview = item.preview {
                                    NavigationLink(value: preview) {
                                        ModernPosterCard(title: item.name,
                                                         subtitle: item.releaseInfo ?? Self.typeLabel(item.type),
                                                         imageURL: preview.poster)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button(role: .destructive) { store.remove(item) } label: {
                                            Label("Remove from library", systemImage: "bookmark.slash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, NuvioSpacing.lg)
            }
            .background(NuvioTheme.background)
            .navigationTitle("Library")
            .toolbar {
                // Trakt watchlist + collection (TraktListView).
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        TraktListView()
                    } label: {
                        Label("Trakt", systemImage: "list.bullet.rectangle")
                    }
                }
            }
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(for: MetaPreview.self) { item in
                MetaDetailsView(preview: item)
            }
        }
    }

    // MARK: - Filtering

    private var typeKeys: [String] {
        let order = ["movie", "series", "tv", "show", "anime"]
        let keys = Set(store.items.map { $0.type.lowercased() })
        return keys.sorted { lhs, rhs in
            let a = order.firstIndex(of: lhs) ?? order.count
            let b = order.firstIndex(of: rhs) ?? order.count
            return a == b ? lhs < rhs : a < b
        }
    }

    private var genreFiltered: [LibraryItem] {
        guard let genreFilter else { return store.items }
        return store.items.filter { $0.genres.contains { $0.caseInsensitiveCompare(genreFilter) == .orderedSame } }
    }

    private var visible: [LibraryItem] {
        let typed = genreFiltered.filter { typeFilter == nil || $0.type.lowercased() == typeFilter }
        switch sort {
        case .addedDesc: return typed.sorted { $0.addedAt > $1.addedAt }
        case .addedAsc: return typed.sorted { $0.addedAt < $1.addedAt }
        case .titleAsc: return typed.sorted { Self.titleKey($0.name) < Self.titleKey($1.name) }
        case .titleDesc: return typed.sorted { Self.titleKey($0.name) > Self.titleKey($1.name) }
        }
    }

    private var genres: [String] {
        var seen = Set<String>()
        return store.items.flatMap(\.genres).filter { seen.insert($0.lowercased()).inserted }.sorted()
    }

    static func titleKey(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^(the|an|a)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .lowercased()
    }

    static func typeLabel(_ type: String) -> String {
        type.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    // MARK: - Filter row

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NuvioSpacing.sm) {
                chip("All (\(genreFiltered.count))", selected: typeFilter == nil) { typeFilter = nil }
                ForEach(typeKeys, id: \.self) { key in
                    let count = genreFiltered.filter { $0.type.lowercased() == key }.count
                    chip("\(Self.typeLabel(key)) (\(count))", selected: typeFilter == key) { typeFilter = key }
                }
                Menu {
                    ForEach(Sort.allCases) { option in
                        Button { sortKey = option.rawValue } label: {
                            if option == sort { Label(option.rawValue, systemImage: "checkmark") } else { Text(option.rawValue) }
                        }
                    }
                } label: {
                    menuLabel("Sort: \(sort.rawValue)")
                }
                if !genres.isEmpty {
                    Menu {
                        Button { genreFilter = nil } label: {
                            if genreFilter == nil { Label("All", systemImage: "checkmark") } else { Text("All") }
                        }
                        ForEach(genres, id: \.self) { genre in
                            Button { genreFilter = genre } label: {
                                if genreFilter == genre { Label(genre, systemImage: "checkmark") } else { Text(genre) }
                            }
                        }
                    } label: {
                        menuLabel("Genre: \(genreFilter ?? "All")")
                    }
                }
            }
        }
    }

    private func chip(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text.localized)
                .nuvioText(.button)
                .foregroundStyle(selected ? NuvioTheme.onAccent : NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.lg)
                .padding(.vertical, NuvioSpacing.sm)
                .background(selected ? NuvioTheme.accent : NuvioTheme.backgroundCard, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text.localized)
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
        }
        .nuvioText(.button)
        .foregroundStyle(NuvioTheme.textPrimary)
        .padding(.horizontal, NuvioSpacing.lg)
        .padding(.vertical, NuvioSpacing.sm)
        .background(NuvioTheme.backgroundCard, in: Capsule())
    }
}
