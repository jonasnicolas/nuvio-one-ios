import SwiftUI

/// The Trakt watchlist and collection (GET /sync/watchlist/movies,shows and
/// /sync/collection/movies,shows) as a poster grid; a poster opens the
/// usual details screen (ids.imdb -> "tt..." id, type movie / series).
/// Reached from Library (toolbar) and Settings > Trakt.
struct TraktListView: View {
    enum Kind: String, CaseIterable, Identifiable {
        case watchlist = "Watchlist"
        case collection = "Collection"
        var id: String { rawValue }
    }

    @ObservedObject private var auth = TraktAuth.shared
    @ObservedObject private var cache = TraktListCache.shared
    @State private var kind: Kind

    init(initialKind: Kind = .watchlist) {
        _kind = State(initialValue: initialKind)
    }

    private var items: [TraktListItem]? {
        kind == .watchlist ? cache.watchlist : cache.collection
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NuvioSpacing.lg) {
                Picker("List", selection: $kind) {
                    ForEach(Kind.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                if !auth.isConnected {
                    message("Connect Trakt in Settings > Trakt to see your \(kind.rawValue.lowercased()).")
                } else if let error = cache.lastError {
                    VStack(alignment: .leading, spacing: NuvioSpacing.sm) {
                        Text(error)
                            .nuvioText(.bodyCompact)
                            .foregroundStyle(NuvioTheme.error)
                            .textSelection(.enabled)
                        Button("Try again") { Task { await reload(force: true) } }
                    }
                } else if let list = items {
                    if list.isEmpty {
                        message("Your Trakt \(kind.rawValue.lowercased()) is empty.")
                    } else {
                        grid(list)
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, NuvioSpacing.xl)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, NuvioSpacing.lg)
        }
        .background(NuvioTheme.background)
        .navigationTitle("Trakt")
        .toolbarBackground(NuvioTheme.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .refreshable { await reload(force: true) }
        .task(id: kind) { await reload(force: false) }
    }

    private func reload(force: Bool) async {
        await cache.load(watchlist: kind == .watchlist, force: force)
    }

    private func grid(_ list: [TraktListItem]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 114.3, maximum: 130), spacing: NuvioSpacing.md)],
                  alignment: .leading, spacing: NuvioSpacing.lg) {
            ForEach(list) { item in
                NavigationLink {
                    MetaDetailsView(preview: item.preview)
                } label: {
                    ModernPosterCard(title: item.preview.name,
                                     subtitle: item.preview.releaseInfo ?? LibraryView.typeLabel(item.preview.type),
                                     imageURL: item.preview.poster)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .nuvioText(.bodyCompact)
            .foregroundStyle(NuvioTheme.textSecondary)
            .padding(.top, NuvioSpacing.xl)
    }
}
