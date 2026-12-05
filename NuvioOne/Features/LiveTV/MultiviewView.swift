import Combine
import SwiftUI

/// Which pane the channel picker fills.
struct MultiviewPickerTarget: Identifiable {
    let pane: Int
    var id: Int { pane }
}

/// Live TV Multiview (MultiviewScreen.kt): 1 to 4 live channels at once, each
/// pane its own libVLC player, one with the sound. Tap a pane to give it the
/// sound; double-tap (or "Full screen") grows it to fill the screen while the
/// others keep playing silently underneath, swipe left / right there to flip
/// to the next pane. The floating bar (it fades after 5 s, a tap brings it
/// back) has the layout, the channel picker, full screen, "Open in player"
/// (the focused channel in the single player) and which pane has the sound;
/// the close button never fades. Channels set aside with "Add to Multiview"
/// start in the first panes; otherwise the picker opens on pane 1.
struct MultiviewView: View {
    /// Plays the focused pane full screen in the single player: the channels on
    /// screen and the focused one's index. The caller closes Multiview first.
    var onOpenSingle: (([LiveChannel], Int) -> Void)? = nil

    @StateObject private var session = MultiviewSession()
    @ObservedObject private var store = LiveTVStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var pickerTarget: MultiviewPickerTarget?
    @State private var layoutOpen = false
    /// One pane grown to fill the screen (a temporary zoom, never saved).
    @State private var zoomedPane: Int?
    @State private var overlaysShown = true
    @State private var overlayTask: Task<Void, Never>?
    @State private var seeded = false

    var body: some View {
        GeometryReader { geo in
            let area = geo.size
            ZStack(alignment: .topLeading) {
                Color.black
                ForEach(session.visibleTiles) { tile in
                    pane(tile, area: area)
                }
            }
            .frame(width: area.width, height: area.height)
        }
        .padding(zoomedPane == nil ? 3 : 0)
        .background(Color.black)
        .ignoresSafeArea()
        .overlay(alignment: .top) { topBar.padding(.top, 8) }
        .overlay(alignment: .topTrailing) { closeButton }
        .overlay(alignment: .bottom) { pausedNote }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .animation(.easeInOut(duration: 0.25), value: zoomedPane)
        .animation(.easeInOut(duration: 0.45), value: overlaysShown)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.onForeground()
            showOverlays()
        }
        .task {
            await store.loadIfNeeded()
            // Let the cover finish appearing before the picker sheet may open over it.
            try? await Task.sleep(nanoseconds: 400_000_000)
            seed()
        }
        .onDisappear {
            overlayTask?.cancel()
            session.release()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: session.onBackground()
            case .active:
                session.validate()
                session.onForeground()
            default: break
            }
        }
        // Parental locks, refreshed playlists: re-checked a moment after the store changes.
        .onReceive(store.objectWillChange.debounce(for: .milliseconds(300), scheduler: RunLoop.main)) { _ in
            session.validate()
        }
        .sheet(item: $pickerTarget, onDismiss: { showOverlays() }) { target in
            picker(for: target.pane)
        }
    }

    // MARK: - Panes

    @ViewBuilder
    private func pane(_ tile: MultiviewTile, area: CGSize) -> some View {
        let index = session.tiles.firstIndex { $0 === tile } ?? 0
        let bounds = session.layout.bounds
        let full = zoomedPane == index
        let hidden = zoomedPane != nil && !full
        let base = bounds.indices.contains(index) ? bounds[index].rect(in: area).insetBy(dx: 3, dy: 3) : .zero
        let rect = full ? CGRect(origin: .zero, size: area) : base
        MultiviewPaneView(
            tile: tile,
            number: index + 1,
            hasSound: index == session.focusedPane && !session.soundPaused,
            focused: index == session.focusedPane,
            overlaysShown: overlaysShown,
            fullScreen: full,
            onTap: { tapped(index) },
            onToggleFull: { toggleFull(index) },
            onPick: { openPicker(index) },
            onRetry: { session.retry(index) },
            onClear: { session.clear(index) },
            onRemove: session.layout.paneCount > 1 ? { () -> Void in remove(index) } : nil
        )
        .frame(width: max(rect.width, 1), height: max(rect.height, 1))
        .position(x: rect.midX, y: rect.midY)
        .opacity(hidden ? 0 : 1)
        .allowsHitTesting(!hidden)
        .zIndex(full ? 1 : 0)
        // Full screen: swipe left / right flips to the next pane with something in it.
        .gesture(DragGesture(minimumDistance: 40).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) else { return }
            flip(from: index, forward: value.translation.width < 0)
        }, including: full ? .all : .subviews)
    }

    /// paneClick: the tapped pane gets the sound; an empty one opens the picker.
    private func tapped(_ index: Int) {
        showOverlays()
        session.focus(index)
        if session.tile(index)?.channel == nil { openPicker(index) }
    }

    private func toggleFull(_ index: Int) {
        showOverlays()
        if zoomedPane == index {
            zoomedPane = nil
        } else if session.tile(index)?.channel != nil {
            zoomedPane = index
            session.focus(index)
        }
    }

    /// multiviewNextFullPane: the next pane with something in it, going round.
    private func flip(from index: Int, forward: Bool) {
        let filled = session.visibleTiles.indices.filter { session.tiles[$0].channel != nil }
        guard let at = filled.firstIndex(of: index), filled.count > 1 else { return }
        let next = filled[(at + (forward ? 1 : -1) + filled.count) % filled.count]
        zoomedPane = next
        session.focus(next)
        showOverlays()
    }

    private func remove(_ index: Int) {
        zoomedPane = nil
        session.remove(index)
        MultiviewLayoutMemory.save(session.layout)
    }

    private func openPicker(_ index: Int) {
        pickerTarget = MultiviewPickerTarget(pane: index)
    }

    private func applyLayout(_ layout: MultiviewLayout) {
        zoomedPane = nil
        session.setLayout(layout)
        MultiviewLayoutMemory.save(layout)
        showOverlays()
    }

    /// The queued channels start in the first panes (2 to 4 of them); with none
    /// queued the picker opens on pane 1 (the source opens its editor at once).
    private func seed() {
        guard !seeded else { return }
        seeded = true
        let open = store.unlockedChannels
        let chosen: [LiveChannel] = session.queuedKeys.compactMap { key in open.first { $0.key == key } }
        guard !chosen.isEmpty else {
            if session.visibleTiles.allSatisfy({ $0.channel == nil }) { openPicker(0) }
            return
        }
        let count = min(max(chosen.count, 2), MultiviewSessionLimits.maxPanes)
        if session.layout.paneCount != count { session.setLayout(MultiviewLayout.with(paneCount: count)) }
        for (pane, channel) in chosen.enumerated() where pane < count {
            session.assign(channel, to: pane)
        }
        if chosen.count < count { openPicker(chosen.count) }
    }

    private func openSingle() {
        let channels = session.filledChannels
        guard let onOpenSingle,
              let focused = session.tile(session.focusedPane)?.channel,
              let index = channels.firstIndex(where: { $0.key == focused.key }) else { return }
        overlayTask?.cancel()
        session.release()
        onOpenSingle(channels, index)
    }

    private func close() {
        overlayTask?.cancel()
        session.release()
        dismiss()
    }

    /// MULTIVIEW_OVERLAY_MS: the bar, the pane names and edges fade together
    /// 5 s after the last touch, never while a picker is open.
    private func showOverlays() {
        overlaysShown = true
        overlayTask?.cancel()
        overlayTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: MultiviewSessionLimits.overlaySeconds * 1_000_000_000)
            guard !Task.isCancelled, pickerTarget == nil, !layoutOpen else { return }
            overlaysShown = false
        }
    }

    // MARK: - Bar

    private var focusedHasChannel: Bool { session.tile(session.focusedPane)?.channel != nil }

    private var topBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text("LIVE TV")
                    .font(NuvioFont.inter(size: 9, weight: .semibold))
                    .foregroundStyle(NuvioTheme.textSecondary)
                Text("Multiview")
                    .font(NuvioFont.inter(size: 14, weight: .heavy))
                    .foregroundStyle(NuvioTheme.textPrimary)
            }
            .padding(.trailing, 4)
            Button { layoutOpen = true } label: {
                HStack(spacing: 8) {
                    MultiviewLayoutIcon(layout: session.layout)
                        .frame(width: 26, height: 16)
                    Text(session.layout.title)
                        .font(NuvioFont.inter(size: 13, weight: .bold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textSecondary)
                }
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Layout")
            .popover(isPresented: $layoutOpen) {
                MultiviewLayoutPicker(current: session.layout) { layout in
                    layoutOpen = false
                    applyLayout(layout)
                }
            }
            barDivider
            chip("Channels", icon: "list.bullet", enabled: true) {
                openPicker(session.focusedPane)
            }
            chip(zoomedPane != nil ? "All panes" : "Full screen",
                 icon: zoomedPane != nil ? "rectangle.split.2x2" : "arrow.up.left.and.arrow.down.right",
                 enabled: zoomedPane != nil || focusedHasChannel) {
                if let zoomedPane { toggleFull(zoomedPane) } else { toggleFull(session.focusedPane) }
            }
            if onOpenSingle != nil {
                chip("Open in player", icon: "play.rectangle", enabled: focusedHasChannel) { openSingle() }
            }
            barDivider
            Text(session.soundPaused ? "Paused" : "Sound: P\(session.focusedPane + 1)")
                .font(NuvioFont.inter(size: 12, weight: .medium))
                .foregroundStyle(NuvioTheme.textSecondary)
                .padding(.trailing, 4)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(
            LinearGradient(colors: [NuvioTheme.glassPanelTop, NuvioTheme.glassPanelMiddle, NuvioTheme.glassPanelBottom],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        }
        .opacity(overlaysShown ? 1 : 0)
        .allowsHitTesting(overlaysShown)
    }

    private var barDivider: some View {
        Rectangle().fill(NuvioTheme.divider).frame(width: 1, height: 18)
    }

    private func chip(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            showOverlays()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(title.localized).font(NuvioFont.inter(size: 13, weight: .medium))
            }
            .foregroundStyle(enabled ? NuvioTheme.textPrimary : NuvioTheme.textTertiary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    /// Always on screen, so Multiview can be left at any time.
    private var closeButton: some View {
        Button { close() } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.title)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .padding(14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(overlaysShown ? 1 : 0.55)
        .accessibilityLabel("Close Multiview")
    }

    @ViewBuilder
    private var pausedNote: some View {
        if session.soundPaused {
            Text("Playback paused. Tap a pane to resume.")
                .font(NuvioFont.inter(size: 13, weight: .medium))
                .foregroundStyle(NuvioTheme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
                .padding(.bottom, 14)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Picker

    private func picker(for pane: Int) -> some View {
        let tile = session.tile(pane)
        var others: [String: Int] = [:]
        for (index, item) in session.visibleTiles.enumerated() where index != pane {
            if let key = item.channel?.key { others[key] = index + 1 }
        }
        var failed = false
        if let status = tile?.status, case .failed = status { failed = true }
        return MultiviewChannelPicker(
            pane: pane,
            current: tile?.channel,
            failed: failed,
            otherPanes: others,
            canRemovePane: session.layout.paneCount > 1,
            onSelect: { channel in
                // Re-checked against the parental locks when picked.
                guard !store.isLocked(channel) else { return }
                session.assign(channel, to: pane)
                session.focus(pane)
            },
            onClear: { session.clear(pane) },
            onRetry: { session.retry(pane) },
            onRemovePane: { remove(pane) }
        )
    }
}

// MARK: - Pane

/// One video pane (MultiviewDesign.kt MultiviewPane): the picture, its number,
/// logo, name and what's on now; "SOUND" on the pane with the sound (a faint
/// speaker once the overlays fade); Loading / Stream unavailable with the
/// reason, Retry and Change; a quiet "Reconnecting..." mark after 4 s. A pane
/// that is loading or has failed keeps its name and edge
/// (multiviewPaneKeepsLabel). Long-press for the pane's menu.
struct MultiviewPaneView: View {
    @ObservedObject var tile: MultiviewTile
    let number: Int
    let hasSound: Bool
    let focused: Bool
    let overlaysShown: Bool
    let fullScreen: Bool
    let onTap: () -> Void
    let onToggleFull: () -> Void
    let onPick: () -> Void
    let onRetry: () -> Void
    let onClear: () -> Void
    let onRemove: (() -> Void)?

    private var empty: Bool { tile.channel == nil }

    private var failure: String? {
        if case .failed(let message) = tile.status { return message }
        return nil
    }

    private var keepsLabel: Bool { tile.status == .loading || failure != nil }
    private var labelShown: Bool { overlaysShown || keepsLabel }

    var body: some View {
        ZStack {
            (empty ? Color.white.opacity(0.025) : Color.black)
            if !empty {
                VLCVideoSurface(view: tile.surface)
                    .id(ObjectIdentifier(tile.surface))
                    .allowsHitTesting(false)
            }
            // Tap layer above the video (libVLC's views swallow touches).
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onToggleFull() }
                .onTapGesture { onTap() }
            centerStatus
            if empty {
                tag("Pane \(number)", background: Color.white.opacity(0.08), foreground: NuvioTheme.textSecondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
            } else if labelShown, let channel = tile.channel {
                nameLabel(channel)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if hasSound && !empty {
                soundMark
                    .padding(9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .allowsHitTesting(false)
            }
            if tile.showReconnecting && tile.status == .reconnecting {
                tag("Reconnecting…", background: Color.black.opacity(0.72), foreground: NuvioTheme.textSecondary)
                    .padding(9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : 12, style: .continuous))
        .overlay { edge }
        .scaleEffect(focused && overlaysShown && !fullScreen ? 1.01 : 1)
        .contextMenu { menu }
    }

    @ViewBuilder
    private var centerStatus: some View {
        if empty {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.06), in: Circle())
                Text("Add a channel")
                    .font(NuvioFont.inter(size: 14, weight: .bold))
                    .foregroundStyle(NuvioTheme.textPrimary)
                Text("Tap to pick a channel")
                    .font(NuvioFont.inter(size: 11))
                    .foregroundStyle(NuvioTheme.textSecondary)
            }
            .allowsHitTesting(false)
        } else if let failure {
            VStack(spacing: 6) {
                Text("Stream unavailable")
                    .font(NuvioFont.inter(size: 14, weight: .bold))
                    .foregroundStyle(NuvioTheme.textPrimary)
                Text(failure)
                    .font(NuvioFont.inter(size: 11))
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                HStack(spacing: 8) {
                    statusButton("Retry", icon: "arrow.clockwise", action: onRetry)
                    statusButton("Change", icon: "list.bullet", action: onPick)
                }
                .padding(.top, 4)
            }
            .padding(20)
        } else if tile.status == .loading || (tile.status == .playing && tile.isBuffering) {
            VStack(spacing: 6) {
                ProgressView().tint(.white)
                if tile.status == .loading {
                    Text("Loading")
                        .font(NuvioFont.inter(size: 13, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textPrimary)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func nameLabel(_ channel: LiveChannel) -> some View {
        HStack(spacing: 7) {
            tag("P\(number)", background: Color.white.opacity(0.14), foreground: NuvioTheme.textPrimary)
            if let logo = channel.logo {
                AsyncImage(url: logo) { image in
                    image.resizable().aspectRatio(contentMode: .fit)
                } placeholder: {
                    Color.clear
                }
                .frame(width: 22, height: 16)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(channel.name)
                    .font(NuvioFont.inter(size: 12, weight: .heavy))
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .lineLimit(1)
                if let show = EPGStore.shared.now(for: channel) {
                    Text(show.title)
                        .font(NuvioFont.inter(size: 10))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(1)
                }
                if focused && overlaysShown {
                    Text(fullScreen ? "Double-tap: all panes" : "Double-tap: full screen")
                        .font(NuvioFont.inter(size: 10))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            if focused && overlaysShown {
                Button(action: onPick) {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change channel")
            }
        }
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .background(Color(hex: 0x0D0D0F, alpha: 0.72), in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 360, alignment: .leading)
    }

    @ViewBuilder
    private var soundMark: some View {
        if labelShown {
            HStack(spacing: 4) {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 10, weight: .bold))
                Text("SOUND").font(NuvioFont.inter(size: 9, weight: .black))
            }
            .foregroundStyle(NuvioTheme.onAccent)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(NuvioTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        } else {
            // What is left when everything else has faded: which pane the sound comes from.
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.55))
                .frame(width: 20, height: 20)
                .background(Color.black.opacity(0.30), in: Circle())
        }
    }

    @ViewBuilder
    private var edge: some View {
        if !fullScreen {
            if focused && overlaysShown {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NuvioTheme.focusRing, lineWidth: 3)
            } else if empty {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
            } else if labelShown {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NuvioTheme.border, lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button(action: onPick) {
            Label(empty ? "Pick a channel" : "Change channel", systemImage: "list.bullet")
        }
        if !empty {
            Button(action: onToggleFull) {
                Label(fullScreen ? "All panes" : "Full screen",
                      systemImage: fullScreen ? "rectangle.split.2x2" : "arrow.up.left.and.arrow.down.right")
            }
            if failure != nil {
                Button(action: onRetry) { Label("Retry", systemImage: "arrow.clockwise") }
            }
            Button(action: onClear) { Label("Clear pane", systemImage: "xmark.square") }
        }
        if let onRemove {
            Button(role: .destructive, action: onRemove) { Label("Remove pane", systemImage: "rectangle.badge.minus") }
        }
    }

    private func tag(_ text: String, background: Color, foreground: Color) -> some View {
        Text(text.localized)
            .font(NuvioFont.inter(size: 10, weight: .heavy))
            .foregroundStyle(foreground)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(background, in: RoundedRectangle(cornerRadius: 5))
    }

    private func statusButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title.localized).font(NuvioFont.inter(size: 12, weight: .semibold))
            }
            .foregroundStyle(NuvioTheme.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Layouts

/// The layout as a small picture, the same pane positions the screen uses
/// (MultiviewDesign.kt MultiviewLayoutIcon).
struct MultiviewLayoutIcon: View {
    let layout: MultiviewLayout
    var color: Color = Color.white.opacity(0.8)

    var body: some View {
        Canvas { context, size in
            for bounds in layout.bounds {
                let inner = bounds.rect(in: size).insetBy(dx: 1.5, dy: 1.5)
                let rect = CGRect(x: inner.minX, y: inner.minY, width: max(inner.width, 1), height: max(inner.height, 1))
                context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
            }
        }
    }
}

/// MultiviewPicker.kt MultiviewLayoutPicker: every layout with its picture; a tap applies it.
struct MultiviewLayoutPicker: View {
    let current: MultiviewLayout
    let onPick: (MultiviewLayout) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MULTIVIEW")
                .font(NuvioFont.inter(size: 10, weight: .semibold))
                .foregroundStyle(NuvioTheme.textSecondary)
            Text("Layout")
                .font(NuvioFont.inter(size: 17, weight: .semibold))
                .foregroundStyle(NuvioTheme.textPrimary)
                .padding(.bottom, 6)
            ForEach(MultiviewLayout.pickerOrder) { layout in
                Button { onPick(layout) } label: {
                    HStack(spacing: 12) {
                        MultiviewLayoutIcon(layout: layout, color: Color.white.opacity(0.85))
                            .frame(width: 48, height: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(layout.title)
                                .font(NuvioFont.inter(size: 15, weight: .semibold))
                                .foregroundStyle(NuvioTheme.textPrimary)
                            Text(layout.subtitle)
                                .font(NuvioFont.inter(size: 11))
                                .foregroundStyle(NuvioTheme.textSecondary)
                        }
                        Spacer(minLength: 8)
                        if layout == current {
                            Text("CURRENT")
                                .font(NuvioFont.inter(size: 9, weight: .heavy))
                                .foregroundStyle(NuvioTheme.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(layout == current ? Color.white.opacity(0.08) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 340)
        .presentationCompactAdaptation(.popover)
        .presentationBackground(NuvioTheme.panel)
    }
}

// MARK: - Channel picker

/// MultiviewPicker.kt MultiviewChannelPicker, for touch: search (every word in
/// the name, number or group) or a group (Favorites, Recently watched, All
/// channels, then the playlists' groups; locked and empty groups left out),
/// then the channels. Locked channels are never offered. Clear, Retry and
/// Remove pane act on the pane being filled.
struct MultiviewChannelPicker: View {
    let pane: Int
    let current: LiveChannel?
    let failed: Bool
    /// Channel key -> the other pane (1-based) already showing it.
    let otherPanes: [String: Int]
    let canRemovePane: Bool
    let onSelect: (LiveChannel) -> Void
    let onClear: () -> Void
    let onRetry: () -> Void
    let onRemovePane: () -> Void

    @ObservedObject private var store = LiveTVStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("livetv.multiview_group") private var groupId = ChannelGroup.all
    @State private var query = ""

    private var groups: [ChannelGroup] { store.groups.filter { !$0.locked && $0.count > 0 } }

    private var options: [LiveChannel] {
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { return MultiviewSearch.channels(store.unlockedChannels, query: text) }
        let id = groups.contains(where: { $0.id == groupId }) ? groupId : ChannelGroup.all
        return store.channels(in: id).filter { !store.isLocked($0) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("", text: $query, prompt: Text("Search channels").foregroundStyle(NuvioTheme.textTertiary))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .padding(.horizontal, NuvioSpacing.md)
                    .frame(height: 40)
                    .background(NuvioTheme.backgroundCard, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, NuvioSpacing.md)
                    .padding(.top, NuvioSpacing.sm)
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    groupChips
                }
                channelList
            }
            .background(NuvioTheme.background)
            .navigationTitle("Pane \(pane + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(NuvioTheme.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if failed {
                        Button { onRetry(); dismiss() } label: { Label("Retry", systemImage: "arrow.clockwise") }
                    }
                    if current != nil {
                        Button { onClear(); dismiss() } label: { Label("Clear", systemImage: "xmark.square") }
                    }
                    if canRemovePane {
                        Button(role: .destructive) { onRemovePane(); dismiss() } label: {
                            Label("Remove pane", systemImage: "rectangle.badge.minus")
                        }
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(groups) { item in
                    let selected = item.id == groupId || (item.id == ChannelGroup.all && !groups.contains(where: { $0.id == groupId }))
                    Button { groupId = item.id } label: {
                        HStack(spacing: 4) {
                            Text(item.title).lineLimit(1)
                            Text("\(item.count)").foregroundStyle(selected ? NuvioTheme.onAccent.opacity(0.7) : NuvioTheme.textTertiary)
                        }
                        .font(NuvioFont.inter(size: 13, weight: .medium))
                        .foregroundStyle(selected ? NuvioTheme.onAccent : NuvioTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(selected ? NuvioTheme.accent : NuvioTheme.backgroundCard, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, NuvioSpacing.md)
            .padding(.vertical, NuvioSpacing.sm)
        }
    }

    @ViewBuilder
    private var channelList: some View {
        let list = options
        if list.isEmpty {
            VStack {
                Spacer()
                Text(store.unlockedChannels.isEmpty
                     ? "No available channels. Add a playlist in Live TV settings."
                     : "No matching channels.")
                    .font(NuvioFont.inter(size: 14))
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(24)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            List {
                ForEach(list) { channel in
                    Button {
                        onSelect(channel)
                        dismiss()
                    } label: {
                        row(channel)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(channel.key == current?.key ? NuvioTheme.surfaceVariant : NuvioTheme.background)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ channel: LiveChannel) -> some View {
        HStack(spacing: NuvioSpacing.md) {
            Text(channel.number > 0 ? "\(channel.number)" : "")
                .font(NuvioFont.inter(size: 12))
                .foregroundStyle(NuvioTheme.textTertiary)
                .frame(width: 44, alignment: .trailing)
            AsyncImage(url: channel.logo) { image in
                image.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                RoundedRectangle(cornerRadius: 4).fill(NuvioTheme.backgroundCard)
            }
            .frame(width: 56, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                    .font(NuvioFont.inter(size: 15, weight: .medium))
                    .foregroundStyle(NuvioTheme.textPrimary)
                    .lineLimit(1)
                if let now = EPGStore.shared.now(for: channel) {
                    Text("\(LiveTime.range(now)) · \(now.title)")
                        .font(NuvioFont.inter(size: 12))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(1)
                } else if !query.isEmpty {
                    Text(channel.group)
                        .font(NuvioFont.inter(size: 12))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if channel.key == current?.key {
                badge("Playing here")
            } else if let other = otherPanes[channel.key] {
                badge("P\(other)")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func badge(_ text: String) -> some View {
        Text(text.localized)
            .font(NuvioFont.inter(size: 10, weight: .heavy))
            .foregroundStyle(NuvioTheme.textPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
    }
}
