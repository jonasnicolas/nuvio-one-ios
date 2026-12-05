import SwiftUI
import UIKit

/// "Mark intro" in the player: IntroDB has no documented submit API (and the
/// Android app never sent submissions), so the player captures the intro's
/// start and end, copies them as text and opens introdb.app, where the user
/// pastes them into the site's submission form.
@MainActor
final class IntroMarkStore: ObservableObject {
    static let shared = IntroMarkStore()

    struct Marks: Equatable {
        var startMs: Int64?
        var endMs: Int64?
    }

    /// Per title / episode (the stream's video id), for this app session.
    @Published private(set) var marks: [String: Marks] = [:]

    func marks(for key: String) -> Marks {
        marks[key] ?? Marks(startMs: nil, endMs: nil)
    }

    func setStart(_ key: String, ms: Int64) {
        var current = marks(for: key)
        current.startMs = ms
        marks[key] = current
    }

    func setEnd(_ key: String, ms: Int64) {
        var current = marks(for: key)
        current.endMs = ms
        marks[key] = current
    }

    func clear(_ key: String) {
        marks[key] = nil
    }

    /// 83000 -> "01:23 (83 s)".
    static func describe(_ ms: Int64) -> String {
        let total = max(0, Int(ms / 1000))
        return String(format: "%02d:%02d", total / 60, total % 60) + " (\(total) s)"
    }
}

/// The player's "Mark intro" menu. `currentMs` reads the playback time when
/// an action is tapped; `onMessage` shows the player's toast.
struct IntroMarkMenu<Badge: View>: View {
    let stream: PlayableStream
    let currentMs: () -> Int64
    let onMessage: (String) -> Void
    let badge: Badge

    @ObservedObject private var store = IntroMarkStore.shared

    init(stream: PlayableStream,
         currentMs: @escaping () -> Int64,
         onMessage: @escaping (String) -> Void,
         @ViewBuilder badge: () -> Badge) {
        self.stream = stream
        self.currentMs = currentMs
        self.onMessage = onMessage
        self.badge = badge()
    }

    private var key: String { stream.videoId ?? stream.title }

    private var imdbId: String? {
        if let id = IntroDBProvider.imdbId(stream.videoId ?? "") { return id }
        return IntroDBProvider.imdbId(stream.progress?.contentId ?? "")
    }

    var body: some View {
        let current = store.marks(for: key)
        Menu {
            Section("Mark intro") {
                Button {
                    let ms = currentMs()
                    store.setStart(key, ms: ms)
                    onMessage("Intro start: " + IntroMarkStore.describe(ms))
                } label: {
                    Text(current.startMs.map { "Intro starts here (" + IntroMarkStore.describe($0) + ")" } ?? "Intro starts here")
                }
                Button {
                    let ms = currentMs()
                    store.setEnd(key, ms: ms)
                    onMessage("Intro end: " + IntroMarkStore.describe(ms))
                } label: {
                    Text(current.endMs.map { "Intro ends here (" + IntroMarkStore.describe($0) + ")" } ?? "Intro ends here")
                }
                Button {
                    submit(current)
                } label: {
                    Text("Submit to IntroDB")
                }
                .disabled(current.startMs == nil || current.endMs == nil)
                if current.startMs != nil || current.endMs != nil {
                    Button(role: .destructive) {
                        store.clear(key)
                    } label: {
                        Text("Clear marks")
                    }
                }
            }
        } label: {
            badge
        }
        .accessibilityLabel("Mark intro")
    }

    private func submit(_ current: IntroMarkStore.Marks) {
        guard let start = current.startMs, let end = current.endMs else { return }
        guard end > start else {
            onMessage("The intro must end after it starts.")
            return
        }
        var lines: [String] = ["IntroDB submission"]
        lines.append("Title: " + (stream.progress?.name ?? stream.title))
        lines.append("IMDb ID: " + (imdbId ?? "unknown"))
        if let season = stream.progress?.season, let episode = stream.progress?.episode {
            lines.append("Season \(season), Episode \(episode)")
        } else if (stream.contentType ?? "").lowercased() == "movie" {
            lines.append("Movie")
        }
        lines.append("Intro start: " + IntroMarkStore.describe(start))
        lines.append("Intro end: " + IntroMarkStore.describe(end))
        UIPasteboard.general.string = lines.joined(separator: "\n")
        if let url = URL(string: "https://introdb.app/") {
            UIApplication.shared.open(url)
        }
        onMessage("Times copied. Paste them on introdb.app.")
    }
}
