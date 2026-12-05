import SwiftUI

/// The TV guide grid (the source's LiveTvGuideScreen, TiviMate style):
/// a header panel with the picked programme, then one row per channel:
/// channel cell (number right-aligned, logo, name, bold when it's the last
/// played) and its programmes on a time line. The visible window is
/// 2 hours (WINDOW_MS) in 30-minute slots (SLOT_MS); the line scrolls
/// sideways through the next day. A red line marks now (showNowLine).
/// Row height 38 (Guide Size STANDARD). Empty rows read "No information".
/// Catch-up (CatchupUrlBuilder.isAvailable): when a listed channel has an
/// archive, the line starts 6 hours back (scrolled to now on open); a past
/// programme within the channel's archive shows a replay mark and a tap
/// plays it from the archive ("Play from archive" in the header too).
struct GuideGridView: View {
    let channels: [LiveChannel]
    let onPlay: (Int) -> Void
    /// Plays a past programme of the channel at that index from the archive.
    var onCatchup: ((Int, EPGProgram) -> Void)? = nil
    /// Opens the channel's schedule (long-press on the channel cell).
    var onSchedule: ((LiveChannel) -> Void)? = nil
    /// Long-press "Add to Multiview" (LiveTvGuideScreen.kt iptv_gear_add_multiview).
    var onAddToMultiview: ((LiveChannel) -> Void)? = nil

    @ObservedObject private var epg = EPGStore.shared
    @ObservedObject private var store = LiveTVStore.shared
    @State private var picked: (channel: LiveChannel, program: EPGProgram)?

    private let rowHeight: CGFloat = 38 * 1.25      // touch-friendly STANDARD
    private let channelWidth: CGFloat = 210
    private let slot: TimeInterval = 30 * 60
    private let windowSpan: TimeInterval = 26 * 3600
    /// How far back the line starts when a channel has catch-up.
    private static let catchupLookBack: TimeInterval = 6 * 3600
    private static let nowAnchor = "guide-now"

    var body: some View {
        GeometryReader { geo in
            let rows = Array(channels.prefix(Self.maxRows))
            let hasCatchup = rows.contains(where: { $0.catchup != nil && $0.stalkerRef == nil })
            let lookBack: TimeInterval = hasCatchup ? Self.catchupLookBack : 0
            let start = Self.windowStart().addingTimeInterval(-lookBack)
            let span = windowSpan + lookBack
            // 2 hours fill the space beside the channel column.
            let perSecond = max((geo.size.width - channelWidth) / 7200, 0.08)
            let totalWidth = CGFloat(span) * perSecond
            let nowX = CGFloat(Date().timeIntervalSince(start)) * perSecond
            VStack(spacing: 0) {
                header
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 28)
                            ForEach(Array(rows.enumerated()), id: \.element.key) { index, channel in
                                channelCell(channel)
                                    .frame(width: channelWidth, height: rowHeight)
                                    .contentShape(Rectangle())
                                    .onTapGesture { onPlay(index) }
                                    .contextMenu {
                                        if let onSchedule {
                                            Button("Show schedule") { onSchedule(channel) }
                                        }
                                        if let onAddToMultiview {
                                            Button("Add to Multiview") { onAddToMultiview(channel) }
                                        }
                                    }
                            }
                        }
                        .frame(width: channelWidth)
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                ZStack(alignment: .topLeading) {
                                    // Scroll target half an hour before now (padding, not
                                    // offset, so its laid-out frame is where it shows).
                                    Color.clear
                                        .frame(width: 1, height: 1)
                                        .padding(.leading, max(nowX - CGFloat(slot) * perSecond, 0))
                                        .id(Self.nowAnchor)
                                    VStack(alignment: .leading, spacing: 0) {
                                        ruler(start: start, span: span, perSecond: perSecond, width: totalWidth)
                                        ForEach(Array(rows.enumerated()), id: \.element.key) { index, channel in
                                            programRow(channel, index: index, start: start, span: span,
                                                       perSecond: perSecond, width: totalWidth)
                                        }
                                    }
                                    // Now line.
                                    Rectangle()
                                        .fill(Color.red)
                                        .frame(width: 2, height: 28 + rowHeight * CGFloat(rows.count))
                                        .offset(x: nowX)
                                        .allowsHitTesting(false)
                                }
                                .frame(width: totalWidth, alignment: .leading)
                            }
                            .onAppear {
                                DispatchQueue.main.async { proxy.scrollTo(Self.nowAnchor, anchor: .topLeading) }
                            }
                            .onChange(of: lookBack) { _, _ in
                                DispatchQueue.main.async { proxy.scrollTo(Self.nowAnchor, anchor: .topLeading) }
                            }
                        }
                    }
                    if channels.count > Self.maxRows {
                        Text("Showing the first \(Self.maxRows) of \(channels.count) channels. Pick a group to see the rest.")
                            .font(NuvioFont.inter(size: 12)).foregroundStyle(NuvioTheme.textTertiary)
                            .padding(12)
                    }
                }
            }
        }
    }

    static let maxRows = 300

    // MARK: - Header (GuideHeader: the picked programme)

    @ViewBuilder
    private var header: some View {
        if let picked {
            HStack(alignment: .top, spacing: 14) {
                AsyncImage(url: picked.channel.logo) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: { Color.clear }
                    .frame(width: 72, height: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(picked.program.title).font(NuvioFont.inter(size: 18, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textPrimary).lineLimit(1)
                    Text("\(picked.channel.name) · \(LiveTime.range(picked.program))")
                        .font(NuvioFont.inter(size: 12)).foregroundStyle(NuvioTheme.textSecondary)
                    if let description = picked.program.description {
                        Text(description).font(NuvioFont.inter(size: 12)).foregroundStyle(NuvioTheme.textSecondary).lineLimit(2)
                    }
                }
                Spacer()
                if let index = channels.firstIndex(where: { $0.key == picked.channel.key }),
                   let onCatchup, picked.program.stop <= Date(),
                   CatchupURLBuilder.isAvailable(picked.channel, picked.program) {
                    Button { onCatchup(index, picked.program) } label: {
                        Label("Play from archive", systemImage: "clock.arrow.circlepath")
                            .nuvioText(.button)
                            .foregroundStyle(NuvioTheme.onAccent)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(NuvioTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                } else if let index = channels.firstIndex(where: { $0.key == picked.channel.key }) {
                    Button { onPlay(index) } label: {
                        Label(picked.program.isLive ? "Watch" : "Watch channel", systemImage: "play.fill")
                            .nuvioText(.button)
                            .foregroundStyle(NuvioTheme.onAccent)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(NuvioTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(NuvioTheme.backgroundCard)
        }
    }

    // MARK: - Cells

    private func channelCell(_ channel: LiveChannel) -> some View {
        HStack(spacing: 8) {
            Text(channel.number > 0 ? "\(channel.number)" : "")
                .font(NuvioFont.inter(size: 12)).monospacedDigit()
                .foregroundStyle(NuvioTheme.textTertiary)
                .frame(width: 34, alignment: .trailing)
            AsyncImage(url: channel.logo) { $0.resizable().aspectRatio(contentMode: .fit) } placeholder: {
                RoundedRectangle(cornerRadius: 3).fill(NuvioTheme.backgroundCard)
            }
            .frame(width: 44, height: 26)
            Text(channel.name)
                .font(NuvioFont.inter(size: 13, weight: channel.key == store.lastChannelKey ? .bold : .regular))
                .foregroundStyle(NuvioTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(NuvioTheme.border).frame(height: 0.5) }
        .overlay(alignment: .trailing) { Rectangle().fill(NuvioTheme.border).frame(width: 0.5) }
    }

    private func ruler(start: Date, span: TimeInterval, perSecond: CGFloat, width: CGFloat) -> some View {
        let slots = Int(span / slot)
        return ZStack(alignment: .topLeading) {
            ForEach(0..<slots, id: \.self) { index in
                let time = start.addingTimeInterval(TimeInterval(index) * slot)
                Text(LiveTime.time(time))
                    .font(NuvioFont.inter(size: 11, weight: .medium))
                    .foregroundStyle(NuvioTheme.textSecondary)
                    .padding(.leading, 4)
                    .frame(width: CGFloat(slot) * perSecond, height: 28, alignment: .leading)
                    .overlay(alignment: .leading) { Rectangle().fill(NuvioTheme.border).frame(width: 0.5) }
                    .offset(x: CGFloat(TimeInterval(index) * slot) * perSecond)
            }
        }
        .frame(width: width, height: 28, alignment: .topLeading)
    }

    private func programRow(_ channel: LiveChannel, index: Int, start: Date, span: TimeInterval,
                            perSecond: CGFloat, width: CGFloat) -> some View {
        let end = start.addingTimeInterval(span)
        let now = Date()
        let programs = (epg.programs[channel.key] ?? []).filter { $0.stop > start && $0.start < end }
        return ZStack(alignment: .topLeading) {
            if programs.isEmpty {
                cell(title: "No information", subtitle: nil, live: false, width: width - 2)
                    .onTapGesture { onPlay(index) }
            }
            ForEach(programs) { program in
                let from = max(program.start, start)
                let to = min(program.stop, end)
                let cellWidth = max(CGFloat(to.timeIntervalSince(from)) * perSecond - 2, 4)
                // A past show still in the channel's archive: replay mark, a tap plays it.
                let replay = onCatchup != nil && program.stop <= now && CatchupURLBuilder.isAvailable(channel, program, now: now)
                cell(title: program.title, subtitle: LiveTime.range(program), live: program.isLive, width: cellWidth,
                     selected: picked?.program == program && picked?.channel.key == channel.key, replay: replay)
                    .offset(x: CGFloat(from.timeIntervalSince(start)) * perSecond)
                    .onTapGesture {
                        picked = (channel, program)
                        if replay { onCatchup?(index, program) }
                    }
            }
        }
        .frame(width: width, height: rowHeight, alignment: .topLeading)
    }

    private func cell(title: String, subtitle: String?, live: Bool, width: CGFloat, selected: Bool = false,
                      replay: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                if replay && width > 30 {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NuvioTheme.textSecondary)
                        .accessibilityLabel("Catch-up")
                }
                Text(title).font(NuvioFont.inter(size: 12, weight: .semibold)).foregroundStyle(NuvioTheme.textPrimary).lineLimit(1)
            }
            if let subtitle, width > 90 {
                Text(subtitle).font(NuvioFont.inter(size: 10)).foregroundStyle(NuvioTheme.textTertiary).lineLimit(1)
            }
        }
        .padding(.horizontal, 6)
        .frame(width: width, height: rowHeight - 2, alignment: .leading)
        .background(live ? NuvioTheme.backgroundCard.opacity(1) : NuvioTheme.backgroundCard.opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? Color.white : .clear, lineWidth: 2))
        .padding(.vertical, 1)
        .contentShape(Rectangle())
    }

    /// The window starts on the slot before now (30-minute boundary), so
    /// the current programmes are in view.
    static func windowStart() -> Date {
        let now = Date().timeIntervalSince1970
        let slotStart = (now / 1800).rounded(.down) * 1800
        return Date(timeIntervalSince1970: slotStart - 1800)
    }
}
