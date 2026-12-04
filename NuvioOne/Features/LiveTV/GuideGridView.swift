import SwiftUI

/// The TV guide grid (the source's LiveTvGuideScreen, TiviMate style):
/// a header panel with the picked programme, then one row per channel:
/// channel cell (number right-aligned, logo, name, bold when it's the last
/// played) and its programmes on a time line. The visible window is
/// 2 hours (WINDOW_MS) in 30-minute slots (SLOT_MS); the line scrolls
/// sideways through the next day. A red line marks now (showNowLine).
/// Row height 38 (Guide Size STANDARD). Empty rows read "No information".
struct GuideGridView: View {
    let channels: [LiveChannel]
    let onPlay: (Int) -> Void

    @ObservedObject private var epg = EPGStore.shared
    @ObservedObject private var store = LiveTVStore.shared
    @State private var picked: (channel: LiveChannel, program: EPGProgram)?

    private let rowHeight: CGFloat = 38 * 1.25      // touch-friendly STANDARD
    private let channelWidth: CGFloat = 210
    private let slot: TimeInterval = 30 * 60
    private let windowSpan: TimeInterval = 26 * 3600

    var body: some View {
        GeometryReader { geo in
            let start = Self.windowStart()
            // 2 hours fill the space beside the channel column.
            let perSecond = max((geo.size.width - channelWidth) / 7200, 0.08)
            let rows = Array(channels.prefix(Self.maxRows))
            let totalWidth = CGFloat(windowSpan) * perSecond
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
                            }
                        }
                        .frame(width: channelWidth)
                        ScrollView(.horizontal, showsIndicators: false) {
                            ZStack(alignment: .topLeading) {
                                VStack(alignment: .leading, spacing: 0) {
                                    ruler(start: start, perSecond: perSecond, width: totalWidth)
                                    ForEach(Array(rows.enumerated()), id: \.element.key) { index, channel in
                                        programRow(channel, index: index, start: start, perSecond: perSecond, width: totalWidth)
                                    }
                                }
                                // Now line.
                                Rectangle()
                                    .fill(Color.red)
                                    .frame(width: 2, height: 28 + rowHeight * CGFloat(rows.count))
                                    .offset(x: CGFloat(Date().timeIntervalSince(start)) * perSecond)
                                    .allowsHitTesting(false)
                            }
                            .frame(width: totalWidth, alignment: .leading)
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
                if let index = channels.firstIndex(where: { $0.key == picked.channel.key }) {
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

    private func ruler(start: Date, perSecond: CGFloat, width: CGFloat) -> some View {
        let slots = Int(windowSpan / slot)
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

    private func programRow(_ channel: LiveChannel, index: Int, start: Date, perSecond: CGFloat, width: CGFloat) -> some View {
        let end = start.addingTimeInterval(windowSpan)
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
                cell(title: program.title, subtitle: LiveTime.range(program), live: program.isLive, width: cellWidth,
                     selected: picked?.program == program && picked?.channel.key == channel.key)
                    .offset(x: CGFloat(from.timeIntervalSince(start)) * perSecond)
                    .onTapGesture { picked = (channel, program) }
            }
        }
        .frame(width: width, height: rowHeight, alignment: .topLeading)
    }

    private func cell(title: String, subtitle: String?, live: Bool, width: CGFloat, selected: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(NuvioFont.inter(size: 12, weight: .semibold)).foregroundStyle(NuvioTheme.textPrimary).lineLimit(1)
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
