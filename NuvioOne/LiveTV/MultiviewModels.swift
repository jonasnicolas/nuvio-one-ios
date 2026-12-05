import CoreGraphics
import Foundation

// Live TV Multiview: the layouts, the "Add to Multiview" queue and the picker's
// search, ported from the source's livetv/multiview/ package
// (MultiviewSessionCore.kt, MultiviewUiPolicy.kt, MultiviewQueue.kt,
// MultiviewPicker.kt). Playback lives in Features/LiveTV/MultiviewSession.swift.

/// The screen arrangements (MultiviewSessionCore.kt MultiviewLayout). ONE..FOUR
/// come first and in this order: "the layout with N panes" is the first entry
/// with that count; the others are alternative arrangements with the same count.
enum MultiviewLayout: String, CaseIterable, Identifiable {
    case one, two, three, four, twoStacked, threeWideTop, threeBigLeft, fourWideTop

    var id: String { rawValue }

    var paneCount: Int {
        switch self {
        case .one: return 1
        case .two, .twoStacked: return 2
        case .three, .threeWideTop, .threeBigLeft: return 3
        case .four, .fourWideTop: return 4
        }
    }

    /// The first layout with `count` panes (clamped to 1...4).
    static func with(paneCount count: Int) -> MultiviewLayout {
        let wanted = min(max(count, 1), MultiviewSessionLimits.maxPanes)
        return allCases.first { $0.paneCount == wanted } ?? .two
    }

    /// MultiviewUiPolicy.kt multiviewPaneBounds: fractions of the video area,
    /// one per visible pane in pane order.
    var bounds: [MultiviewPaneBounds] {
        switch self {
        case .one:
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 1, bottom: 1)]
        case .two:
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 0.5, bottom: 1),
                    MultiviewPaneBounds(id: 1, left: 0.5, top: 0, right: 1, bottom: 1)]
        case .three:
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 0.5, bottom: 0.5),
                    MultiviewPaneBounds(id: 1, left: 0.5, top: 0, right: 1, bottom: 0.5),
                    MultiviewPaneBounds(id: 2, left: 0, top: 0.5, right: 1, bottom: 1)]
        case .four:
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 0.5, bottom: 0.5),
                    MultiviewPaneBounds(id: 1, left: 0.5, top: 0, right: 1, bottom: 0.5),
                    MultiviewPaneBounds(id: 2, left: 0, top: 0.5, right: 0.5, bottom: 1),
                    MultiviewPaneBounds(id: 3, left: 0.5, top: 0.5, right: 1, bottom: 1)]
        case .twoStacked:
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 1, bottom: 0.5),
                    MultiviewPaneBounds(id: 1, left: 0, top: 0.5, right: 1, bottom: 1)]
        case .threeWideTop:
            // One wide pane on top, two below.
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 1, bottom: 0.6),
                    MultiviewPaneBounds(id: 1, left: 0, top: 0.6, right: 0.5, bottom: 1),
                    MultiviewPaneBounds(id: 2, left: 0.5, top: 0.6, right: 1, bottom: 1)]
        case .threeBigLeft:
            // One big pane on the left, two stacked on the right.
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 0.6, bottom: 1),
                    MultiviewPaneBounds(id: 1, left: 0.6, top: 0, right: 1, bottom: 0.5),
                    MultiviewPaneBounds(id: 2, left: 0.6, top: 0.5, right: 1, bottom: 1)]
        case .fourWideTop:
            // One wide pane on top, three in a row below.
            return [MultiviewPaneBounds(id: 0, left: 0, top: 0, right: 1, bottom: 0.6),
                    MultiviewPaneBounds(id: 1, left: 0, top: 0.6, right: 1.0 / 3.0, bottom: 1),
                    MultiviewPaneBounds(id: 2, left: 1.0 / 3.0, top: 0.6, right: 2.0 / 3.0, bottom: 1),
                    MultiviewPaneBounds(id: 3, left: 2.0 / 3.0, top: 0.6, right: 1, bottom: 1)]
        }
    }

    /// MultiviewPicker.kt MULTIVIEW_LAYOUT_CHOICES: the title and the line under it.
    var title: String {
        switch self {
        case .one: return "1 screen"
        case .two, .twoStacked: return "2 screens"
        case .three, .threeWideTop, .threeBigLeft: return "3 screens"
        case .four, .fourWideTop: return "4 screens"
        }
    }

    var subtitle: String {
        switch self {
        case .one: return "Full screen"
        case .two: return "Side by side"
        case .twoStacked: return "Stacked"
        case .three: return "2 on top, 1 wide below"
        case .threeWideTop: return "1 wide on top, 2 below"
        case .threeBigLeft: return "1 big on the left, 2 right"
        case .four: return "2 x 2"
        case .fourWideTop: return "1 wide on top, 3 below"
        }
    }

    /// The order the layout picker lists them in (MULTIVIEW_LAYOUT_CHOICES).
    static let pickerOrder: [MultiviewLayout] = [.one, .two, .twoStacked, .three, .threeWideTop,
                                                 .threeBigLeft, .four, .fourWideTop]
}

/// One pane's rectangle as fractions of the video area (MultiviewPaneBounds).
struct MultiviewPaneBounds: Hashable {
    let id: Int
    let left: CGFloat
    let top: CGFloat
    let right: CGFloat
    let bottom: CGFloat

    func rect(in size: CGSize) -> CGRect {
        CGRect(x: left * size.width, y: top * size.height,
               width: (right - left) * size.width, height: (bottom - top) * size.height)
    }
}

/// MultiviewSessionCore.kt MultiviewBufferBudget.MAX_PANES and the playback
/// limits MultiviewPlaybackSession.kt applies to every pane.
enum MultiviewSessionLimits {
    static let maxPanes = 4
    /// setBufferDurationsMs(1_500, ...): a small buffer per pane instead of the
    /// single player's 3 s.
    static let networkCachingMs = 1500
    /// setMaxVideoSize(1280, 720): libVLC's adaptive (HLS / DASH) module picks
    /// variants no larger than this. Plain TS streams play at their own size.
    static let mediaOptions = [":adaptive-maxwidth=1280", ":adaptive-maxheight=720"]
    /// scheduleReconnect: at most 6 tries, waiting attempt x 2 s (10 s at most),
    /// counting again after 60 s of good playback.
    static let maxReconnects = 6
    static let recoveredAfter: TimeInterval = 60
    /// The source's ExoPlayer reports a stream it can't open; libVLC can sit in
    /// "opening" for a long time, so a pane that shows nothing in this long fails.
    static let openTimeout: TimeInterval = 25
    /// MultiviewDesign.kt RECONNECT_MARK_AFTER_MS.
    static let reconnectMarkAfter: TimeInterval = 4
    /// MultiviewUiPolicy.kt MULTIVIEW_OVERLAY_MS.
    static let overlaySeconds: UInt64 = 5
}

/// Channels set aside with "Add to Multiview" (MultiviewQueue.kt). Multiview
/// takes them when it opens and starts with them in its panes. Held in memory
/// only, as channel keys; each is re-checked against the parental locks.
@MainActor
enum MultiviewQueue {
    static let capacity = MultiviewSessionLimits.maxPanes
    private static var keys: [String] = []

    /// How many are set aside now, or -1 when Multiview is already full.
    @discardableResult
    static func add(_ key: String) -> Int {
        if keys.contains(key) { return keys.count }
        if keys.count >= capacity { return -1 }
        keys.append(key)
        return keys.count
    }

    /// Hands over the set-aside channels and empties the list.
    static func take() -> [String] {
        let taken = keys
        keys = []
        return taken
    }

    /// addAndAnnounce: adds the channel and returns the notice to show
    /// (strings_iptv_multiview.xml iptv_mv_queue_*; "the guide's top row" is
    /// the Live TV toolbar's Multiview button here).
    static func addAndDescribe(_ key: String) -> String {
        let before = keys.contains(key)
        let count = add(key)
        if count < 0 { return "Multiview already has \(capacity) channels. Open Multiview to change them." }
        if before { return "Already in Multiview (\(count) of \(capacity))." }
        return "Added to Multiview (\(count) of \(capacity)). Open Multiview from the Live TV toolbar."
    }
}

/// Remembers the layout last used, so Multiview opens the way it was left
/// (MultiviewPicker.kt MultiviewLayoutMemory; a plain preference, not synced).
enum MultiviewLayoutMemory {
    private static let key = "livetv.multiview_layout"

    static func load() -> MultiviewLayout? {
        UserDefaults.standard.string(forKey: key).flatMap { MultiviewLayout(rawValue: $0) }
    }

    static func save(_ layout: MultiviewLayout) {
        UserDefaults.standard.set(layout.rawValue, forKey: key)
    }
}

/// MultiviewUiPolicy.kt searchMultiviewChannels: every term must appear in the
/// channel's name, number or group; at most `limit` results. The caller passes
/// only channels the parental locks allow.
enum MultiviewSearch {
    static func channels(_ options: [LiveChannel], query: String, limit: Int = 200) -> [LiveChannel] {
        let terms = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty, limit > 0 else { return [] }
        var matches: [LiveChannel] = []
        for channel in options {
            let searchable = "\(channel.name)\n\(channel.number)\n\(channel.group)".lowercased()
            if terms.allSatisfy({ searchable.contains($0) }) {
                matches.append(channel)
                if matches.count == limit { break }
            }
        }
        return matches
    }
}
