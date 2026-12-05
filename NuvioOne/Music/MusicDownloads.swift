import Combine
import Foundation
import Network

/// Offline music (the source's music/MusicDownloads.kt): a track's audio is
/// saved on the device and played from there first. Wi-Fi only by default
/// (wifiOnlyDownloads = true): on a metered network, downloads wait.
/// YouTube tracks save the AAC stream (itag 140); Navidrome tracks their
/// raw stream. Files live in Application Support/MusicDownloads.
@MainActor
final class MusicDownloads: ObservableObject {
    static let shared = MusicDownloads()

    enum State: Equatable {
        case waiting
        case downloading(Double)
        case done
        case failed(String)
    }

    struct Entry: Codable, Identifiable {
        let item: MusicItem
        let file: String
        var id: String { item.id }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var states: [String: State] = [:]
    @Published var wifiOnly: Bool {
        didSet { UserDefaults.standard.set(wifiOnly, forKey: "music.wifi_only_downloads"); pump() }
    }
    @Published private(set) var onMeteredNetwork = false

    private var queue: [MusicItem] = []
    private var active: String?
    private let monitor = NWPathMonitor()
    private let indexKey = "music.downloads_v1"

    private init() {
        wifiOnly = UserDefaults.standard.object(forKey: "music.wifi_only_downloads") as? Bool ?? true
        if let data = UserDefaults.standard.data(forKey: indexKey),
           let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded.filter { FileManager.default.fileExists(atPath: Self.url(for: $0.file).path) }
            for entry in entries { states[entry.id] = .done }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            let metered = path.isExpensive || path.isConstrained
            Task { @MainActor in
                self?.onMeteredNetwork = metered
                self?.pump()
            }
        }
        monitor.start(queue: DispatchQueue(label: "music.downloads.network"))
    }

    var downloaded: [MusicItem] { entries.map(\.item) }

    func isDownloaded(_ item: MusicItem) -> Bool { states[item.id] == .done }

    /// The saved file, when there is one (the player checks this first).
    func localURL(for item: MusicItem) -> URL? {
        guard let entry = entries.first(where: { $0.id == item.id }) else { return nil }
        let url = Self.url(for: entry.file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func download(_ items: [MusicItem]) {
        for item in items where item.isPlayable && states[item.id] != .done && !queue.contains(where: { $0.id == item.id }) {
            queue.append(item)
            states[item.id] = .waiting
        }
        pump()
    }

    func remove(_ item: MusicItem) {
        if let entry = entries.first(where: { $0.id == item.id }) {
            try? FileManager.default.removeItem(at: Self.url(for: entry.file))
        }
        entries.removeAll { $0.id == item.id }
        queue.removeAll { $0.id == item.id }
        states[item.id] = nil
        save()
    }

    private func pump() {
        guard active == nil, !queue.isEmpty else { return }
        if wifiOnly && onMeteredNetwork { return }
        let item = queue.removeFirst()
        active = item.id
        states[item.id] = .downloading(0)
        Task {
            await fetch(item)
            active = nil
            pump()
        }
    }

    private func fetch(_ item: MusicItem) async {
        var source = item.streamURL
        var headers: [String: String] = [:]
        if source == nil, let videoId = item.videoId,
           let response = try? await InnerTubeClient.shared.player(videoId: videoId) {
            // A file needs a progressive URL, not an HLS playlist.
            source = (response.streamingData?.adaptiveFormats ?? [])
                .first { $0.itag == 140 && $0.url != nil }?.url.flatMap { URL(string: $0) }
            if let ua = response.servedByUserAgent { headers["User-Agent"] = ua }
        }
        guard let source else {
            states[item.id] = .failed("This track can't be downloaded.")
            return
        }
        // WebDAV files need the server's Basic auth header.
        headers.merge(MusicWebDav.shared.headers(for: source)) { current, _ in current }
        var request = URLRequest(url: source)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        do {
            let (temp, response) = try await URLSession.shared.download(for: request, delegate: nil)
            guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else {
                states[item.id] = .failed("The server refused the download.")
                return
            }
            // AVPlayer reads the format from the extension: keep the
            // server's (Navidrome raw can be FLAC / MP3), else m4a (AAC).
            let suggested = (response.suggestedFilename as NSString?)?.pathExtension.lowercased() ?? ""
            let ext = ["mp3", "flac", "m4a", "mp4", "aac", "ogg", "opus", "wav"].contains(suggested) ? suggested : "m4a"
            let name = item.id.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression) + "." + ext
            let target = Self.url(for: name)
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temp, to: target)
            entries.removeAll { $0.id == item.id }
            entries.insert(Entry(item: item, file: name), at: 0)
            states[item.id] = .done
            save()
        } catch {
            states[item.id] = .failed(error.localizedDescription)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: indexKey) }
    }

    private static func url(for file: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MusicDownloads").appendingPathComponent(file)
    }
}
