import Combine
import SwiftUI

/// Search across addons (the source's SearchViewModel): every catalog that
/// supports `search` and requires nothing else is queried with
/// extra search=<query>; one result row per catalog. Minimum 2 characters,
/// 350 ms debounce.
@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var rows: [CatalogRow] = []
    @Published var isSearching = false

    private var task: Task<Void, Never>?

    func queryChanged() {
        task?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            rows = []
            isSearching = false
            return
        }
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await self?.search(text)
        }
    }

    private func search(_ text: String) async {
        isSearching = true
        await AddonStore.shared.load()
        let store = AddonStore.shared
        let catalogs = store.enabledAddons.flatMap { ($0.manifest?.catalogs ?? []).filter(\.isSearchable) }
        var results: [String: [MetaPreview]] = [:]
        await withTaskGroup(of: (String, [MetaPreview]).self) { group in
            for catalog in catalogs {
                guard let addon = store.addon(withID: catalog.addonURL) else { continue }
                group.addTask { (catalog.key, await AddonClient.catalog(catalog, addon: addon, extras: [("search", text)])) }
            }
            for await (key, items) in group { results[key] = items }
        }
        guard !Task.isCancelled else { return }
        rows = catalogs.compactMap { catalog in
            guard let items = results[catalog.key], !items.isEmpty else { return nil }
            return CatalogRow(catalog: catalog, title: HomeViewModel.title(for: catalog),
                              items: items, isLoading: false)
        }
        isSearching = false
    }
}

/// The field has a clear (x) button while it holds text (SearchScreen.kt):
/// it empties the query and the results and keeps the keyboard up.
struct SearchView: View {
    @StateObject private var model = SearchViewModel()
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: NuvioSpacing.sm) {
                        TextField("", text: $model.query,
                                  prompt: Text("Search movies and shows").foregroundStyle(NuvioTheme.textTertiary))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($fieldFocused)
                            .foregroundStyle(NuvioTheme.textPrimary)
                        if !model.query.isEmpty {
                            Button {
                                model.query = ""
                                fieldFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(NuvioTheme.textTertiary)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear search")
                        }
                    }
                    .padding(.leading, NuvioSpacing.lg)
                    .padding(.trailing, model.query.isEmpty ? NuvioSpacing.lg : NuvioSpacing.sm)
                    .frame(height: 48)
                    .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 20)
                    .padding(.vertical, NuvioSpacing.lg)
                    .onChange(of: model.query) { _, _ in model.queryChanged() }

                    if model.isSearching && model.rows.isEmpty {
                        ProgressView().tint(NuvioTheme.textSecondary).padding(.horizontal, 20)
                    } else if !model.isSearching && model.rows.isEmpty && model.query.count >= 2 {
                        Text("No results.")
                            .nuvioText(.bodyCompact)
                            .foregroundStyle(NuvioTheme.textSecondary)
                            .padding(.horizontal, 20)
                    }

                    ForEach(model.rows) { row in
                        Text(row.title)
                            .nuvioText(NuvioTextStyle(size: 16, weight: .semibold, lineHeight: 24, tracking: 0.15))
                            .foregroundStyle(NuvioTheme.textPrimary)
                            .padding(.leading, 20)
                            .padding(.bottom, NuvioSpacing.Rail.headerBottom)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: NuvioSpacing.md) {
                                ForEach(row.items) { item in
                                    NavigationLink(value: item) {
                                        ModernPosterCard(title: item.name,
                                                         subtitle: item.releaseInfo ?? item.type.capitalized,
                                                         imageURL: item.poster)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        .padding(.bottom, NuvioSpacing.Rail.rowGap)
                    }
                }
            }
            .background(NuvioTheme.background)
            .navigationTitle("Search")
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationDestination(for: MetaPreview.self) { item in
                MetaDetailsView(preview: item)
            }
        }
    }
}
