import SwiftUI

/// Live TV section (the source's LiveTvGuideScreen, simplified for touch
/// until the guide grid lands): a group column (Favorites, Recently
/// watched, All channels, then provider groups with counts) and the
/// channel list (number, logo, name). Tap plays full screen; long-press
/// toggles Favorite. On compact widths the groups become a menu.
struct LiveTVView: View {
    @ObservedObject private var store = LiveTVStore.shared
    @ObservedObject private var epg = EPGStore.shared
    @State private var scheduleFor: LiveChannel?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var group = LiveTVStore.shared.lastGroup
    @State private var query = ""
    @State private var playing: LivePlayback?
    /// A replay picked in the schedule sheet, played once the sheet has closed.
    @State private var pendingPlayback: LivePlayback?
    /// Guide grid (the source's default) or the simple channel list.
    @AppStorage("livetv.guide_view") private var guideView = true
    /// Parental PIN prompt: the group to open, or to remove the lock from.
    @State private var pinPrompt: PinPrompt?
    @State private var pinEntry = ""
    /// Multiview (MultiviewScreen.kt), opened from the toolbar or the player.
    @State private var multiviewOpen = false
    /// The live player's Multiview button: Multiview opens once the player has closed.
    @State private var multiviewAfterPlayer = false
    /// Multiview's "Open in player": the single player opens once Multiview has closed.
    @State private var playAfterMultiview: LivePlayback?
    /// "Added to Multiview (1 of 4)." and the like (LiveTvNotice).
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?

    private struct PinPrompt: Identifiable {
        let group: ChannelGroup
        let removeLock: Bool
        var wrong = false
        var id: String { group.id + (removeLock ? "#remove" : "") }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.sources.isEmpty && store.channels.isEmpty && !store.isLoading {
                    emptyState
                } else if sizeClass == .compact {
                    VStack(spacing: 0) {
                        groupMenu
                        if guideView { guide } else { channelList }
                    }
                } else {
                    HStack(spacing: 0) {
                        groupColumn
                            .frame(width: 260)
                        Divider().overlay(NuvioTheme.border)
                        if guideView { guide } else { channelList }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let notice {
                    Text(notice)
                        .font(NuvioFont.inter(size: 14, weight: .medium))
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(NuvioTheme.backgroundCard, in: Capsule())
                        .overlay { Capsule().strokeBorder(NuvioTheme.border, lineWidth: 1) }
                        .padding(.bottom, 24)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: notice)
            .fullScreenCover(isPresented: $multiviewOpen, onDismiss: {
                if let next = playAfterMultiview {
                    playAfterMultiview = nil
                    playing = next
                }
            }) {
                MultiviewView(onOpenSingle: { channels, index in
                    playAfterMultiview = LivePlayback(channels: channels, index: index)
                    multiviewOpen = false
                })
            }
            .background(NuvioTheme.background)
            .navigationTitle("Live TV")
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Picker("View", selection: $guideView) {
                        Text("Guide").tag(true)
                        Text("List").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // The guide's top-row Multiview button (GuideGearPanel.kt GuideMultiviewButton).
                    Button { multiviewOpen = true } label: {
                        Image(systemName: "rectangle.split.2x2")
                    }
                    .accessibilityLabel("Multiview")
                    .disabled(store.channels.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await store.refresh(force: true)
                            await epg.refreshIfNeeded(channels: store.channels, sources: store.sources, force: true)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(store.isLoading)
                }
            }
            .task {
                await store.loadIfNeeded()
                await epg.refreshIfNeeded(channels: store.channels, sources: store.sources)
            }
            .sheet(item: $scheduleFor, onDismiss: {
                if let pending = pendingPlayback {
                    pendingPlayback = nil
                    playing = pending
                }
            }) { channel in
                ScheduleSheet(channel: channel) { program in
                    let list = visibleChannels
                    if let index = list.firstIndex(where: { $0.key == channel.key }) {
                        pendingPlayback = LivePlayback(channels: list, index: index, catchup: program)
                    } else {
                        pendingPlayback = LivePlayback(channels: [channel], index: 0, catchup: program)
                    }
                    scheduleFor = nil
                }
            }
            .alert(pinTitle, isPresented: Binding(get: { pinPrompt != nil }, set: { if !$0 { pinPrompt = nil } })) {
                SecureField("PIN", text: $pinEntry)
                    .keyboardType(.numberPad)
                Button("Cancel", role: .cancel) { pinPrompt = nil; pinEntry = "" }
                Button(pinPrompt?.removeLock == true ? "Remove parental lock" : "Unlock") { submitPin() }
            } message: {
                if pinPrompt?.wrong == true { Text("Wrong PIN, try again") }
            }
            .fullScreenCover(item: $playing, onDismiss: {
                if multiviewAfterPlayer {
                    multiviewAfterPlayer = false
                    multiviewOpen = true
                }
            }) { playback in
                LiveTVPlayerView(channels: playback.channels, index: playback.index, catchup: playback.catchup,
                                 onMultiview: { channel in
                                     // LiveTvPlayerScreen.kt openMultiview: this channel starts in a pane.
                                     MultiviewQueue.add(channel.key)
                                     multiviewAfterPlayer = true
                                     playing = nil
                                 })
            }
        }
    }

    private var visibleChannels: [LiveChannel] {
        let list = store.channels(in: group)
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return list }
        return store.unlockedChannels.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    private var guide: some View {
        let list = visibleChannels
        let rows = Array(list.prefix(GuideGridView.maxRows))
        return GuideGridView(
            channels: list,
            onPlay: { index in playing = LivePlayback(channels: rows, index: index) },
            onCatchup: { index, program in playing = LivePlayback(channels: rows, index: index, catchup: program) },
            onSchedule: { channel in scheduleFor = channel },
            onAddToMultiview: { channel in announce(MultiviewQueue.addAndDescribe(channel.key)) }
        )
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
                            if item.locked {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(NuvioTheme.textTertiary)
                            }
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
                    .contextMenu { lockMenu(item) }
                }
            }
            .padding(NuvioSpacing.sm)
        }
    }

    private var groupMenu: some View {
        Menu {
            ForEach(store.groups) { item in
                Button { select(item.id) } label: {
                    if item.locked {
                        Label("\(item.title) (\(item.count))", systemImage: "lock.fill")
                    } else {
                        Text("\(item.title) (\(item.count))")
                    }
                }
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

    // MARK: - Parental lock

    private var pinTitle: String {
        guard let pinPrompt else { return "" }
        return pinPrompt.removeLock ? "Enter your PIN to remove the lock" : "\(pinPrompt.group.title) is locked. Enter your PIN"
    }

    /// "Lock with PIN" / "Remove parental lock" (only with a PIN set).
    @ViewBuilder
    private func lockMenu(_ item: ChannelGroup) -> some View {
        let special = [ChannelGroup.all, ChannelGroup.favorites, ChannelGroup.recent].contains(item.id)
        if store.parentalEnabled && !special {
            if store.isGroupLockSet(item.id) {
                Button { pinEntry = ""; pinPrompt = PinPrompt(group: item, removeLock: true) } label: {
                    Label("Remove parental lock", systemImage: "lock.open")
                }
            } else {
                Button {
                    store.setGroupLocked(item.id, true)
                    if group == item.id { select(ChannelGroup.all) }
                } label: {
                    Label("Lock with PIN", systemImage: "lock")
                }
            }
        }
    }

    private func submitPin() {
        guard let prompt = pinPrompt else { return }
        let pin = pinEntry
        pinEntry = ""
        if prompt.removeLock {
            guard store.checkPin(pin) else { return retryPin(prompt) }
            store.setGroupLocked(prompt.group.id, false)
            pinPrompt = nil
        } else {
            guard store.unlock(groupId: prompt.group.id, pin: pin) else { return retryPin(prompt) }
            pinPrompt = nil
            select(prompt.group.id)
        }
    }

    /// Wrong PIN: the prompt comes back saying so.
    private func retryPin(_ prompt: PinPrompt) {
        pinPrompt = nil
        var again = prompt
        again.wrong = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pinPrompt = again }
    }

    /// Shows a short notice at the bottom for 3 s.
    private func announce(_ message: String) {
        notice = message
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    private func select(_ id: String) {
        if let item = store.groups.first(where: { $0.id == id }), item.locked {
            pinEntry = ""
            pinPrompt = PinPrompt(group: item, removeLock: false)
            return
        }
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
                            Button("Show schedule") { scheduleFor = channel }
                            Button("Add to Multiview") { announce(MultiviewQueue.addAndDescribe(channel.key)) }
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
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(channel.name)
                        .nuvioText(.bodyCompact)
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .fontWeight(channel.key == store.lastChannelKey ? .bold : .regular)
                        .lineLimit(1)
                    if channel.catchup != nil && channel.stalkerRef == nil {
                        // Has an archive: past shows replay from its schedule.
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(NuvioTheme.textTertiary)
                            .accessibilityLabel("Catch-up")
                    }
                }
                if let now = epg.now(for: channel) {
                    Text("\(LiveTime.range(now)) · \(now.title)")
                        .nuvioText(.metadata)
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(1)
                    ProgressView(value: now.progress)
                        .tint(NuvioTheme.accent)
                        .frame(maxWidth: 220)
                }
            }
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
            Text("Add your Xtream Codes login, an M3U playlist or a Stalker portal in Settings > Live TV.")
                .nuvioText(.bodyCompact)
                .foregroundStyle(NuvioTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Clock formatting for guide times (use24HourClock = false by default;
/// follows the device setting here).
enum LiveTime {
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    static func range(_ program: EPGProgram) -> String { "\(time(program.start))–\(time(program.stop))" }
}

/// The rest of today's and the coming listings for one channel. On a
/// channel with catch-up the past shows still in its archive come first
/// (CatchupUrlBuilder.isAvailable), with a replay mark; tapping one plays
/// it from the archive. Opens scrolled to the show on now.
struct ScheduleSheet: View {
    let channel: LiveChannel
    /// Plays a past programme from the archive.
    var onCatchup: ((EPGProgram) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private var schedule: [EPGProgram] {
        let now = Date()
        return (EPGStore.shared.programs[channel.key] ?? []).filter { program in
            program.stop > now || (onCatchup != nil && CatchupURLBuilder.isAvailable(channel, program, now: now))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    let items = schedule
                    if items.isEmpty {
                        Text("No information").foregroundStyle(NuvioTheme.textSecondary)
                    }
                    ForEach(items) { program in
                        if program.stop <= Date(), let onCatchup {
                            Button { onCatchup(program) } label: { row(program, replay: true) }
                                .buttonStyle(.plain)
                                .listRowBackground(NuvioTheme.backgroundCard)
                        } else {
                            row(program, replay: false)
                                .listRowBackground(NuvioTheme.backgroundCard)
                        }
                    }
                }
                .onAppear {
                    if let current = schedule.first(where: { $0.stop > Date() }) {
                        DispatchQueue.main.async { proxy.scrollTo(current.id, anchor: .top) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(NuvioTheme.background)
            .foregroundStyle(NuvioTheme.textPrimary)
            .navigationTitle(channel.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func row(_ program: EPGProgram, replay: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(LiveTime.range(program)).font(NuvioFont.inter(size: 13)).foregroundStyle(NuvioTheme.textSecondary)
                if program.isLive {
                    LiveBadge(catchup: false)
                }
                if replay {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textSecondary)
                    Text("Catch-up").font(NuvioFont.inter(size: 12, weight: .medium)).foregroundStyle(NuvioTheme.textSecondary)
                }
            }
            Text(program.title).font(NuvioFont.inter(size: 16, weight: .semibold))
                .foregroundStyle(replay ? NuvioTheme.textSecondary : NuvioTheme.textPrimary)
            if let description = program.description {
                Text(description).font(NuvioFont.inter(size: 13)).foregroundStyle(NuvioTheme.textSecondary).lineLimit(3)
            }
        }
        .contentShape(Rectangle())
    }
}

/// The "LIVE" / "Catch-up" tag (LiveTvPlayerPanel: LIVE on red, catch-up on the accent).
struct LiveBadge: View {
    let catchup: Bool
    var size: CGFloat = 11

    var body: some View {
        Text(catchup ? "Catch-up" : "LIVE")
            .font(NuvioFont.inter(size: size, weight: .bold))
            .foregroundStyle(catchup ? NuvioTheme.onAccent : Color.white)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.2)
            .background(catchup ? NuvioTheme.accent : YTStyle.playerLiveRed, in: RoundedRectangle(cornerRadius: 4))
    }
}

struct LivePlayback: Identifiable {
    let id = UUID()
    let channels: [LiveChannel]
    let index: Int
    /// A past programme to play from the archive instead of live.
    var catchup: EPGProgram? = nil
}

/// Full-screen live playback on libVLC: LIVE badge, info banner (number,
/// name, group) for 5 s (infoBannerSeconds = 5), channel up/down through
/// the current list with wrap-around (swipe or the chevrons), close.
/// Catch-up (LiveTvViewModel.playCatchup / startCatchup): a past programme
/// plays from the archive with a "Catch-up" badge and the programme's
/// title; its links are tried in turn when libVLC fails or nothing plays
/// within 15 s; "Back to live" (or changing channel) returns to live.
struct LiveTVPlayerView: View {
    let channels: [LiveChannel]
    @State var index: Int
    /// The programme playing from the archive; nil = live.
    @State private var replay: EPGProgram?
    @State private var replayLinks: [String] = []
    @State private var replayIndex = 0
    @State private var replayPrimary = ""
    @State private var replayLeadMs: Int64 = 0
    @State private var replayWatchdog: Task<Void, Never>?

    @StateObject private var controller = VLCPlayerController()
    @State private var surface = UIView()
    @State private var bannerVisible = true
    @State private var bannerTask: Task<Void, Never>?
    @State private var resolveFailed = false
    /// A Stalker portal's own failure text (StalkerGateway.failureMessage).
    @State private var resolveMessage: String?
    @Environment(\.dismiss) private var dismiss
    /// The play bar's Multiview button (LiveTvPlayerScreen.kt openMultiview): Multiview,
    /// starting with this channel. Nil where Multiview isn't offered.
    private let onMultiview: ((LiveChannel) -> Void)?

    /// Each catch-up link gets this long to show a picture before the next is tried.
    private static let replayLinkTimeout: UInt64 = 15_000_000_000

    init(channels: [LiveChannel], index: Int, catchup: EPGProgram? = nil,
         onMultiview: ((LiveChannel) -> Void)? = nil) {
        self.channels = channels
        self.onMultiview = onMultiview
        _index = State(initialValue: index)
        _replay = State(initialValue: catchup)
    }

    private var channel: LiveChannel { channels[index] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(view: surface)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            // Tap layer above the video (libVLC's drawable swallows touches).
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showBanner() }
                .gesture(DragGesture(minimumDistance: 40).onEnded { value in
                    if value.translation.height < -40 { zap(+1) } else if value.translation.height > 40 { zap(-1) }
                })

            if resolveFailed || (controller.failed && replay == nil) {
                Text(resolveMessage ?? "This channel isn't playing right now. Try another channel.")
                    .font(NuvioFont.inter(size: 15))
                    .foregroundStyle(.white)
                    .padding(24)
                    .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            } else if controller.isBuffering {
                ProgressView().controlSize(.large).tint(.white)
            }

            VStack {
                HStack(alignment: .top) {
                    LiveBadge(catchup: replay != nil, size: 12)
                        .padding(20)
                    if let replay {
                        Text(replay.title)
                            .font(NuvioFont.inter(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.top, 20)
                        Button { backToLive() } label: {
                            Label("Back to live", systemImage: "dot.radiowaves.left.and.right")
                                .font(NuvioFont.inter(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.white.opacity(0.15), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 14)
                        .padding(.leading, 8)
                    }
                    Spacer()
                    if bannerVisible {
                        VStack(spacing: 0) {
                            iconButton("chevron.up") { zap(-1) }
                            iconButton("chevron.down") { zap(+1) }
                        }
                    }
                    // Live channels only, like multiviewEligible (no catch-up).
                    if let onMultiview, replay == nil {
                        iconButton("rectangle.split.2x2") { onMultiview(channel) }
                            .accessibilityLabel("Multiview")
                    }
                    iconButton("xmark.circle.fill") { dismiss() }
                }
                Spacer()
                if bannerVisible { banner }
            }
        }
        .statusBarHidden(true)
        .onAppear { play() }
        .onChange(of: controller.failed) { _, failed in
            // A catch-up link libVLC couldn't open: the next one (a replay that broke off
            // after it had started isn't retried on other links).
            guard failed, replay != nil, !replayLinks.isEmpty else { return }
            if controller.started { replayFailed() } else { nextReplayLink() }
        }
        .onChange(of: controller.started) { _, started in
            guard started, replay != nil, replayLinks.indices.contains(replayIndex) else { return }
            replayWatchdog?.cancel()
            LiveTVStore.shared.catchupLinkWorked(sourceId: channel.sourceId, url: replayLinks[replayIndex],
                                                 primary: replayPrimary)
            // Whole-minute links start up to a minute early: skip to the point asked for.
            if replayLeadMs >= 1000 { controller.seek(toMs: replayLeadMs) }
        }
        .onDisappear {
            bannerTask?.cancel()
            replayWatchdog?.cancel()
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
                if let replay {
                    Text("Catch-up  \(LiveTime.range(replay))  \(replay.title)")
                        .font(NuvioFont.inter(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let description = replay.description {
                        Text(description)
                            .font(NuvioFont.inter(size: 13))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(2)
                    }
                } else if let now = EPGStore.shared.now(for: channel) {
                    Text("Now  \(LiveTime.range(now))  \(now.title)")
                        .font(NuvioFont.inter(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    ProgressView(value: now.progress).tint(.white).frame(maxWidth: 320)
                    if let next = EPGStore.shared.next(for: channel) {
                        Text("Next  \(LiveTime.time(next.start))  \(next.title)")
                            .font(NuvioFont.inter(size: 13))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                } else {
                    Text(channel.group)
                        .font(NuvioFont.inter(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                }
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
        // Another channel is live TV again.
        replay = nil
        play()
    }

    private func backToLive() {
        replay = nil
        play()
    }

    private func play() {
        resolveFailed = false
        resolveMessage = nil
        replayWatchdog?.cancel()
        replayLinks = []
        let current = channel
        LiveTVStore.shared.didPlay(current)
        showBanner()
        if let program = replay {
            playCatchup(current, program)
        } else if current.stalkerRef != nil {
            // Stalker portal: a fresh create_link for every play (temporary
            // links are never cached).
            controller.stop()
            Task {
                do {
                    let resolved = try await LiveTVStore.shared.resolveStalkerStream(current)
                    if current.key == channel.key {
                        controller.start(url: resolved.0, headers: resolved.1, drawable: surface)
                    }
                } catch {
                    if current.key == channel.key {
                        resolveMessage = (error as? StalkerError)?.errorDescription
                            ?? "The Stalker stream could not be opened. Try again."
                        resolveFailed = true
                    }
                }
            }
        } else if current.url.isEmpty {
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

    // MARK: - Catch-up

    /// LiveTvViewModel.playCatchup: the replay links (server time zone learned first when
    /// needed), then the first of them.
    private func playCatchup(_ current: LiveChannel, _ program: EPGProgram) {
        controller.stop()
        Task {
            let plan = await LiveTVStore.shared.catchupPlan(channel: current, program: program)
            guard current.key == channel.key, replay == program else { return }
            guard let plan, !plan.links.isEmpty else {
                resolveMessage = "This programme can't be replayed. It may be too old for the channel's archive."
                resolveFailed = true
                return
            }
            replayPrimary = plan.primary
            replayLeadMs = plan.leadMs
            replayLinks = plan.links
            startReplayLink(0)
        }
    }

    /// Plays link `position` of the replay; if it shows nothing within 15 s, the next one.
    private func startReplayLink(_ position: Int) {
        guard replayLinks.indices.contains(position) else { replayFailed(); return }
        replayIndex = position
        let link = replayLinks[position]
        guard let url = URL(string: link) else { nextReplayLink(); return }
        controller.start(url: url, headers: channel.headers, drawable: surface)
        replayWatchdog?.cancel()
        replayWatchdog = Task {
            try? await Task.sleep(nanoseconds: Self.replayLinkTimeout)
            guard !Task.isCancelled, replay != nil, !controller.started,
                  replayLinks.indices.contains(replayIndex), replayLinks[replayIndex] == link else { return }
            nextReplayLink()
        }
    }

    private func nextReplayLink() {
        let next = replayIndex + 1
        if replayLinks.indices.contains(next) { startReplayLink(next) } else { replayFailed() }
    }

    private func replayFailed() {
        replayWatchdog?.cancel()
        replayLinks = []
        controller.stop()
        resolveMessage = "This programme couldn't be played from the archive. Try again later, or go back to live."
        resolveFailed = true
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
