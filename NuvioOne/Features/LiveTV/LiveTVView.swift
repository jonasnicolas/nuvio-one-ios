import SwiftUI

/// Live TV section (the source's LiveTvGuideScreen, simplified for touch
/// until the guide grid lands): a group column (Favorites, Recently
/// watched, All channels, then provider groups with counts) and the
/// channel list (number, logo, name). Tap plays full screen; long-press
/// toggles Favorite. On compact widths the groups become a menu.
struct LiveTVView: View {
    @ObservedObject private var store = LiveTVStore.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var group = LiveTVStore.shared.lastGroup
    @State private var query = ""
    @State private var playing: LivePlayback?

    var body: some View {
        NavigationStack {
            Group {
                if store.sources.isEmpty && store.channels.isEmpty && !store.isLoading {
                    emptyState
                } else if sizeClass == .compact {
                    VStack(spacing: 0) {
                        groupMenu
                        channelList
                    }
                } else {
                    HStack(spacing: 0) {
                        groupColumn
                            .frame(width: 260)
                        Divider().overlay(NuvioTheme.border)
                        channelList
                    }
                }
            }
            .background(NuvioTheme.background)
            .navigationTitle("Live TV")
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await store.refresh(force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(store.isLoading)
                }
            }
            .task { await store.loadIfNeeded() }
            .fullScreenCover(item: $playing) { playback in
                LiveTVPlayerView(channels: playback.channels, index: playback.index)
            }
        }
    }

    private var visibleChannels: [LiveChannel] {
        let list = store.channels(in: group)
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return list }
        return store.channels.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    // MARK: - Groups

    private var groupColumn: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(store.groups) { item in
                    Button {
                        select(item.id)
                    } label: {
                        HStack {
                            Text(item.title)
                                .nuvioText(.bodyCompact)
                                .foregroundStyle(item.id == group ? NuvioTheme.onAccent : NuvioTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(item.count)")
                                .nuvioText(.metadata)
                                .foregroundStyle(item.id == group ? NuvioTheme.onAccent : NuvioTheme.textTertiary)
                        }
                        .padding(.horizontal, NuvioSpacing.md)
                        .padding(.vertical, NuvioSpacing.sm)
                        .background(item.id == group ? NuvioTheme.accent : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(NuvioSpacing.sm)
        }
    }

    private var groupMenu: some View {
        Menu {
            ForEach(store.groups) { item in
                Button("\(item.title) (\(item.count))") { select(item.id) }
            }
        } label: {
            HStack {
                Text(store.groups.first { $0.id == group }?.title ?? "All channels")
                    .nuvioText(.button)
                Image(systemName: "chevron.down")
                Spacer()
            }
            .foregroundStyle(NuvioTheme.textPrimary)
            .padding(.horizontal, 20)
            .padding(.vertical, NuvioSpacing.sm)
        }
    }

    private func select(_ id: String) {
        group = id
        store.lastGroup = id
        query = ""
    }

    // MARK: - Channels

    private var channelList: some View {
        VStack(spacing: 0) {
            TextField("", text: $query, prompt: Text("Search channels").foregroundStyle(NuvioTheme.textTertiary))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.horizontal, NuvioSpacing.md)
                .frame(height: 40)
                .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, NuvioSpacing.md)
                .padding(.vertical, NuvioSpacing.sm)

            ForEach(store.sources.filter { store.errors[$0.id] != nil }) { source in
                Text("\(source.name): \(store.errors[source.id] ?? "")")
                    .nuvioText(.metadata)
                    .foregroundStyle(NuvioTheme.error)
                    .padding(.horizontal, NuvioSpacing.md)
            }

            if store.isLoading && store.channels.isEmpty {
                ProgressView().tint(NuvioTheme.textSecondary).padding()
                Spacer()
            } else {
                let list = visibleChannels
                List {
                    ForEach(Array(list.enumerated()), id: \.element.key) { index, channel in
                        Button {
                            playing = LivePlayback(channels: list, index: index)
                        } label: {
                            channelRow(channel)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(NuvioTheme.background)
                        .contextMenu {
                            Button(store.isFavorite(channel) ? "Remove from Favorites" : "Add to Favorites") {
                                store.toggleFavorite(channel)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func channelRow(_ channel: LiveChannel) -> some View {
        HStack(spacing: NuvioSpacing.md) {
            Text(channel.number > 0 ? "\(channel.number)" : "")
                .nuvioText(.metadata)
                .foregroundStyle(NuvioTheme.textTertiary)
                .frame(width: 44, alignment: .trailing)
            AsyncImage(url: channel.logo) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                RoundedRectangle(cornerRadius: 4).fill(NuvioTheme.backgroundCard)
            }
            .frame(width: 56, height: 32)
            Text(channel.name)
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.textPrimary)
                .fontWeight(channel.key == store.lastChannelKey ? .bold : .regular)
                .lineLimit(1)
            Spacer()
            if store.isFavorite(channel) {
                Image(systemName: "star.fill").foregroundStyle(NuvioTheme.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private var emptyState: some View {
        VStack(spacing: NuvioSpacing.md) {
            Image(systemName: "tv")
                .font(.system(size: 44))
                .foregroundStyle(NuvioTheme.textTertiary)
            Text("No Live TV sources yet")
                .nuvioText(.sectionTitle)
                .foregroundStyle(NuvioTheme.textPrimary)
            Text("Add your Xtream Codes login or an M3U playlist in Settings > Live TV.")
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LivePlayback: Identifiable {
    let id = UUID()
    let channels: [LiveChannel]
    let index: Int
}

/// Full-screen live playback on libVLC: LIVE badge, info banner (number,
/// name, group) for 5 s (infoBannerSeconds = 5), channel up/down through
/// the current list with wrap-around (swipe or the chevrons), close.
struct LiveTVPlayerView: View {
    let channels: [LiveChannel]
    @State var index: Int

    @StateObject private var controller = VLCPlayerController()
    @State private var surface = UIView()
    @State private var bannerVisible = true
    @State private var bannerTask: Task<Void, Never>?
    @State private var resolveFailed = false
    @Environment(\.dismiss) private var dismiss

    init(channels: [LiveChannel], index: Int) {
        self.channels = channels
        _index = State(initialValue: index)
    }

    private var channel: LiveChannel { channels[index] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(view: surface)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showBanner() }
                .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                    if value.translation.height < -40 { zap(+1) } else if value.translation.height > 40 { zap(-1) }
                })

            if controller.failed || resolveFailed {
                Text("This channel isn't playing right now. Try another channel.")
                    .font(NuvioFont.inter(size: 15))
                    .foregroundStyle(.white)
                    .padding(24)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            } else if controller.isBuffering {
                ProgressView().controlSize(.large).tint(.white)
            }

            VStack {
                HStack(alignment: .top) {
                    Text("LIVE")
                        .font(NuvioFont.inter(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(YTStyle.playerLiveRed, in: RoundedRectangle(cornerRadius: 4))
                        .padding(20)
                    Spacer()
                    if bannerVisible {
                        VStack(spacing: 0) {
                            iconButton("chevron.up") { zap(-1) }
                            iconButton("chevron.down") { zap(+1) }
                        }
                    }
                    iconButton("xmark.circle.fill") { dismiss() }
                }
                Spacer()
                if bannerVisible { banner }
            }
        }
        .statusBarHidden(true)
        .onAppear { play() }
        .onDisappear {
            bannerTask?.cancel()
            controller.stop()
        }
    }

    private var banner: some View {
        HStack(spacing: NuvioSpacing.md) {
            AsyncImage(url: channel.logo) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                Color.clear
            }
            .frame(width: 72, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.number > 0 ? "\(channel.number)  \(channel.name)" : channel.name)
                    .font(NuvioFont.inter(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                Text(channel.group)
                    .font(NuvioFont.inter(size: 13))
                    .foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
        }
        .padding(16)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
    }

    private func iconButton(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.title)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .padding(12)
        }
    }

    private func zap(_ step: Int) {
        guard !channels.isEmpty else { return }
        index = (index + step + channels.count) % channels.count
        play()
    }

    private func play() {
        resolveFailed = false
        let current = channel
        LiveTVStore.shared.didPlay(current)
        showBanner()
        if current.url.isEmpty {
            Task {
                let resolved = await LiveTVStore.shared.resolveAddonStream(current)
                if let resolved, current.key == channel.key {
                    controller.start(url: resolved.0, headers: resolved.1, drawable: surface)
                } else if current.key == channel.key {
                    resolveFailed = true
                }
            }
        } else if let url = URL(string: current.url) {
            controller.start(url: url, headers: current.headers, drawable: surface)
        } else {
            resolveFailed = true
        }
    }

    private func showBanner() {
        bannerVisible = true
        bannerTask?.cancel()
        bannerTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            bannerVisible = false
        }
    }
}
