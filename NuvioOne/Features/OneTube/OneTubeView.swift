import Combine
import SwiftUI

/// OneTube's own hard-coded palette (DESIGN-SPEC.md section 8, from
/// youtube/YouTubeScreen.kt): OneTube does NOT use the app theme. The whole
/// page also runs at 0.90x density, so every size below is written in the
/// source's units and scaled through `d(_:)`.
enum YTStyle {
    static let density: CGFloat = 0.90
    static func d(_ value: CGFloat) -> CGFloat { value * density }

    static let red = Color(hex: 0xFF0033)
    /// The player LIVE badge red — a different red in the source, kept as-is.
    static let playerLiveRed = Color(hex: 0xE50914)
    static let cardBackground = Color(hex: 0x1C1C1E)
    static let cardFocusedBackground = Color(hex: 0x2E2E34)
    static let gray = Color(hex: 0x9A9AA5)
    static let detailGray = Color(hex: 0x7E7E8A)
    static let chipFocusedBackground = Color(hex: 0x303036)
    static let avatarSignedOut = Color(hex: 0x34343A)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        NuvioFont.inter(size: d(size), weight: weight)
    }
}

/// Tabs mirroring the source's YtTab order, limited to the ones the port
/// can feed without a YouTube account (Subscriptions / History / Playlists /
/// Shorts / Channels need sign-in in the source). Non-Home tabs browse the
/// source's TV topic pages (FEtopics_*), falling back to search when a
/// topic answers empty signed out.
enum OneTubeTab: String, CaseIterable {
    case home, subscriptions, history, live, music, gaming, news, sports

    /// The source's needsSignIn tabs (YtTab): shown only when signed in.
    var needsSignIn: Bool { self == .subscriptions || self == .history }

    static var visible: [OneTubeTab] {
        let signedIn = YouTubeAuth.shared.isSignedIn
        return allCases.filter { !$0.needsSignIn || signedIn }
    }

    var title: String {
        switch self {
        case .home: return "Home"
        case .subscriptions: return "Subscriptions"
        case .history: return "History"
        case .live: return "Live"
        case .music: return "Music"
        case .gaming: return "Gaming"
        case .news: return "News"
        case .sports: return "Sports"
        }
    }

    var topic: InnerTubeClient.Topic? {
        switch self {
        case .home: return nil
        case .subscriptions: return .subscriptions
        case .history: return .history
        case .live: return .live
        case .music: return .music
        case .gaming: return .gaming
        case .news: return .news
        case .sports: return .sports
        }
    }

    var searchQuery: String? {
        switch self {
        case .home, .subscriptions, .history: return nil
        case .live: return "live streams"
        case .music: return "music videos"
        case .gaming: return "gaming"
        case .news: return "news"
        case .sports: return "sports"
        }
    }
}

@MainActor
final class OneTubeViewModel: ObservableObject {
    @Published var items: [VideoItem] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let client = InnerTubeClient.shared

    func loadHome() async {
        guard items.isEmpty else { return }
        await run { try await self.client.homeFeed() }
    }

    func showHome() async {
        await run { try await self.client.homeFeed() }
    }

    func showTopic(_ topic: InnerTubeClient.Topic, fallbackQuery: String?) async {
        await run { try await self.client.topicFeed(topic, fallbackQuery: fallbackQuery) }
    }

    func search(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await run { try await self.client.search(query: trimmed) }
    }

    private func run(_ fetch: () async throws -> [VideoItem]) async {
        isLoading = true
        errorMessage = nil
        do {
            items = try await fetch()
            if items.isEmpty { errorMessage = "No videos came back." }
        } catch let error as InnerTubeError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct OneTubeView: View {
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @StateObject private var model = OneTubeViewModel()
    @State private var selectedTab: OneTubeTab = .home
    @State private var searchOpen = false
    @State private var isSearching = false
    @State private var query = ""
    @State private var playing: VideoItem?
    @State private var accountSignedIn = YouTubeAuth.shared.isSignedIn
    @State private var accountName = YouTubeAuth.shared.accountName

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                tabStrip
                content
            }
            .padding(.horizontal, YTStyle.d(28))
            .padding(.top, YTStyle.d(16))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NuvioTheme.background)
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $playing) { item in
                PlaybackScreen(item: item)
            }
            .task { await model.loadHome() }
            .onAppear {
                accountSignedIn = YouTubeAuth.shared.isSignedIn
                accountName = YouTubeAuth.shared.accountName
            }
        }
    }

    // MARK: - Header (64 dp band, DESIGN-SPEC 8b)

    private var header: some View {
        HStack(spacing: YTStyle.d(12)) {
            if horizontalSizeClass == .regular {
                Text(Date.now, style: .time)
                    .font(YTStyle.font(15, .medium))
                    .foregroundStyle(YTStyle.gray)
            }

            Spacer()

            HStack(spacing: YTStyle.d(10)) {
                mark
                Text("OneTube")
                    .font(YTStyle.font(26, .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: YTStyle.d(searchOpen ? 220 : 320))

            Spacer()

            HStack(spacing: YTStyle.d(12)) {
                if searchOpen {
                    searchField
                }
                iconChip("magnifyingglass") {
                    withAnimation(.easeInOut(duration: 0.2)) { searchOpen.toggle() }
                }
                iconChip("gearshape") {
                    onOpenSettings?()
                }
                accountChip
            }
        }
        .frame(height: YTStyle.d(64))
    }

    @ViewBuilder
    private var mark: some View {
        if let image = BundledImage.oneTubeMark {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: YTStyle.d(36), height: YTStyle.d(36))
        } else {
            RoundedRectangle(cornerRadius: YTStyle.d(8))
                .fill(YTStyle.red)
                .frame(width: YTStyle.d(36), height: YTStyle.d(36))
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.system(size: YTStyle.d(16)))
                        .foregroundStyle(.white)
                }
        }
    }

    private func iconChip(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: YTStyle.d(22)))
                .foregroundStyle(.white)
                .frame(width: YTStyle.d(46), height: YTStyle.d(46))
                .background(YTStyle.cardBackground, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private var searchField: some View {
        HStack(spacing: YTStyle.d(8)) {
            TextField("", text: $query, prompt: Text("Search").foregroundStyle(YTStyle.gray))
                .font(YTStyle.font(18))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { submitSearch() }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: YTStyle.d(24)))
                        .foregroundStyle(YTStyle.gray)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, YTStyle.d(20))
        .padding(.vertical, YTStyle.d(10))
        .frame(width: YTStyle.d(280))
        .background(YTStyle.cardBackground, in: RoundedRectangle(cornerRadius: YTStyle.d(24)))
        .overlay {
            RoundedRectangle(cornerRadius: YTStyle.d(24))
                .stroke(Color.white, lineWidth: 2)
        }
    }

    /// Account chip: the signed-in account's initial and name (device test,
    /// build 36: it said "Sign in" while signed in), or "Sign in". Opens
    /// Settings either way.
    private var accountChip: some View {
        let name = accountSignedIn ? (accountName ?? "Signed in") : nil
        return Button { onOpenSettings?() } label: {
            HStack(spacing: YTStyle.d(9)) {
                Circle()
                    .fill(name == nil ? YTStyle.avatarSignedOut : YTStyle.red)
                    .frame(width: YTStyle.d(28), height: YTStyle.d(28))
                    .overlay {
                        Text(name.map { String($0.prefix(1)).uppercased() } ?? "?")
                            .font(YTStyle.font(12, .bold))
                            .foregroundStyle(.white)
                    }
                if horizontalSizeClass == .regular {
                    Text(name ?? "Sign in")
                        .font(YTStyle.font(14, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }
            .padding(.leading, YTStyle.d(6))
            .padding(.trailing, YTStyle.d(14))
            .padding(.vertical, YTStyle.d(6))
            .background(YTStyle.cardBackground, in: RoundedRectangle(cornerRadius: YTStyle.d(24)))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab strip (DESIGN-SPEC 8c)

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: YTStyle.d(6)) {
                ForEach(OneTubeTab.visible, id: \.self) { tab in
                    tabChip(tab)
                }
            }
            .padding(.top, YTStyle.d(8))
            .padding(.bottom, YTStyle.d(10))
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func tabChip(_ tab: OneTubeTab) -> some View {
        let isSelected = selectedTab == tab && !isSearching
        return Button {
            select(tab)
        } label: {
            Text(tab.title)
                .font(YTStyle.font(16, isSelected ? .bold : .regular))
                .foregroundStyle(.white)
                .padding(.horizontal, YTStyle.d(14))
                .padding(.vertical, YTStyle.d(9))
                .background(isSelected ? YTStyle.red : YTStyle.cardBackground,
                            in: RoundedRectangle(cornerRadius: YTStyle.d(20)))
                .contentShape(RoundedRectangle(cornerRadius: YTStyle.d(20)))
        }
        .buttonStyle(.plain)
    }

    private func select(_ tab: OneTubeTab) {
        selectedTab = tab
        isSearching = false
        Task {
            if let topic = tab.topic {
                await model.showTopic(topic, fallbackQuery: tab.searchQuery)
            } else if let query = tab.searchQuery {
                await model.search(query)
            } else {
                await model.showHome()
            }
        }
    }

    private func submitSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        Task { await model.search(trimmed) }
    }

    // MARK: - Content (grid mode, DESIGN-SPEC 8e/8g)

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.items.isEmpty {
            VStack {
                Spacer()
                ProgressView()
                    .tint(YTStyle.red)
                    .controlSize(.large)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else if let error = model.errorMessage, model.items.isEmpty {
            messageState(error: error)
        } else {
            grid
        }
    }

    private var grid: some View {
        GeometryReader { geo in
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: YTStyle.d(14)),
                        count: columnCount(for: geo.size.width)
                    ),
                    spacing: YTStyle.d(16)
                ) {
                    ForEach(model.items) { item in
                        Button {
                            playing = item
                        } label: {
                            OneTubeCard(item: item)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, YTStyle.d(4))
                .padding(.bottom, YTStyle.d(36))
            }
        }
    }

    /// The source's posters-per-row setting (default 5) is a TV width
    /// assumption; on iOS the count steps down with the available width.
    private func columnCount(for width: CGFloat) -> Int {
        if width >= 1000 { return 5 }
        if width >= 700 { return 4 }
        if width >= 480 { return 3 }
        return 2
    }

    private func messageState(error: String) -> some View {
        VStack(spacing: YTStyle.d(12)) {
            Spacer()
            Text("OneTube unavailable")
                .font(YTStyle.font(22, .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(error)
                .font(YTStyle.font(16))
                .foregroundStyle(YTStyle.gray)
                .multilineTextAlignment(.center)
            Button {
                if isSearching {
                    submitSearch()
                } else {
                    select(selectedTab)
                }
            } label: {
                Text("Retry")
                    .font(YTStyle.font(16, .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, YTStyle.d(14))
                    .padding(.vertical, YTStyle.d(9))
                    .background(YTStyle.red, in: RoundedRectangle(cornerRadius: YTStyle.d(20)))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Video card anatomy (ItemCard, DESIGN-SPEC 8f): radius 14, CardBg fill,
/// 16:9 thumbnail on black, duration/LIVE badge bottom-end offset 6, text
/// block h11/v10 with a fixed-height 2-line title (14.5/19 Medium), channel
/// line #9A9AA5, detail line #7E7E8A. All units pass through the 0.90
/// density scale. Focus chrome (3 pt white border, marquee title, inline
/// preview) is D-pad behavior with no touch equivalent.
private struct OneTubeCard: View {
    let item: VideoItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                Rectangle()
                    .fill(Color.black)
                AsyncImage(url: item.thumbnailURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.clear
                }
                badge
                    .padding(YTStyle.d(6))
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipped()

            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(YTStyle.font(14.5, .medium))
                    .lineSpacing(YTStyle.d(19 - 14.5))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .frame(height: YTStyle.d(40), alignment: .topLeading)

                if let channel = item.channel {
                    Text(channel)
                        .font(YTStyle.font(12))
                        .foregroundStyle(YTStyle.gray)
                        .lineLimit(1)
                } else {
                    Spacer()
                        .frame(height: YTStyle.d(16))
                }

                if let views = item.viewCountText {
                    Text(views)
                        .font(YTStyle.font(11.5))
                        .foregroundStyle(YTStyle.detailGray)
                        .lineLimit(1)
                } else {
                    Spacer()
                        .frame(height: YTStyle.d(16))
                }
            }
            .padding(.horizontal, YTStyle.d(11))
            .padding(.vertical, YTStyle.d(10))
        }
        .background(YTStyle.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: YTStyle.d(14)))
    }

    @ViewBuilder
    private var badge: some View {
        if item.isLive {
            Text("LIVE")
                .font(YTStyle.font(12))
                .foregroundStyle(.white)
                .padding(.horizontal, YTStyle.d(6))
                .padding(.vertical, YTStyle.d(2))
                .background(YTStyle.red, in: RoundedRectangle(cornerRadius: YTStyle.d(4)))
        } else if let duration = item.durationText {
            Text(duration)
                .font(YTStyle.font(12))
                .foregroundStyle(.white)
                .padding(.horizontal, YTStyle.d(6))
                .padding(.vertical, YTStyle.d(2))
                .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: YTStyle.d(4)))
        }
    }
}
