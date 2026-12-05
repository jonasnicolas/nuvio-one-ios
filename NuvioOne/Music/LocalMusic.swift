import AVFoundation
import Combine
import CryptoKit
import Foundation
import UIKit

/// Local music (the source's music/LocalMusicRepository.kt). The source
/// asks MediaStore and walks the device and USB volumes; an iPad has
/// neither, so the port scans a folder the user picks in the Files app
/// (On My iPad, iCloud Drive, a USB drive or an SMB share), kept with a
/// bookmark so it opens again after a relaunch. Like the source it walks
/// up to six levels, skips hidden folders, reads title / artist / album /
/// duration / embedded artwork from the file (AVAsset metadata instead of
/// MediaMetadataRetriever), falls back to the file name and
/// "Unknown Artist", caches artwork once per file and sorts by title.
/// The scan is also kept on disk, so the list shows at once next launch
/// and unchanged files aren't read again.
@MainActor
final class LocalMusic: ObservableObject {
    static let shared = LocalMusic()

    struct Track: Codable, Identifiable, Hashable {
        /// Path relative to the picked folder (stable when the folder moves).
        let path: String
        let title: String
        let artist: String
        let album: String?
        let seconds: Double
        /// File name in the artwork folder.
        let artwork: String?
        let modified: Double
        /// False for formats AVPlayer can't decode (OGG, Opus, WebM).
        let playable: Bool
        var id: String { path }

        var fileExtension: String { (path as NSString).pathExtension.uppercased() }
    }

    /// The source's audioExtensions.
    nonisolated static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "flac", "wav", "ogg", "opus", "aac",
                                                           "webm", "3gp", "mp4", "aif", "aiff", "caf", "oga"]
    /// Listed but not playable: AVPlayer has no OGG / WebM demuxer.
    nonisolated static let unsupportedExtensions: Set<String> = ["ogg", "oga", "opus", "webm"]
    nonisolated static let maxDepth = 6

    @Published private(set) var folderName: String?
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var scanning = false
    @Published private(set) var scanned = 0
    @Published private(set) var error: String?

    private var folderURL: URL?
    private var accessing = false
    private let bookmarkKey = "music.local_folder_bookmark"

    private init() {
        tracks = Self.loadCache()
        restoreFolder()
    }

    var hasFolder: Bool { folderURL != nil }
    var playableTracks: [Track] { tracks.filter { $0.playable } }
    var unsupportedCount: Int { tracks.count - playableTracks.count }

    // MARK: - Folder

    /// Keeps the picked folder: security-scoped access stays open for the
    /// app's lifetime (the player reads files from it), and a bookmark
    /// reopens it next launch. A new folder rescans from scratch.
    func choose(folder url: URL) {
        stopAccess()
        let started = url.startAccessingSecurityScopedResource()
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            if started { url.stopAccessingSecurityScopedResource() }
            error = "Couldn't keep access to that folder. Try another one."
            return
        }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        folderURL = url
        accessing = started
        folderName = url.lastPathComponent
        tracks = []
        Self.saveCache([])
        error = nil
        scan()
    }

    func forgetFolder() {
        stopAccess()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderURL = nil
        folderName = nil
        tracks = []
        Self.saveCache([])
        error = nil
    }

    private func restoreFolder() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            error = "The music folder can't be opened any more. Choose it again."
            return
        }
        accessing = url.startAccessingSecurityScopedResource()
        folderURL = url
        folderName = url.lastPathComponent
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
    }

    private func stopAccess() {
        if accessing { folderURL?.stopAccessingSecurityScopedResource() }
        accessing = false
    }

    // MARK: - Scan

    func scan() {
        guard !scanning else { return }
        guard let folder = folderURL else {
            error = "Choose a folder with your music first."
            return
        }
        scanning = true
        scanned = 0
        error = nil
        let known = Dictionary(tracks.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        Task {
            let files = await Task.detached(priority: .userInitiated) { Self.audioFiles(in: folder) }.value
            guard let files else {
                error = "Couldn't read that folder. Choose it again from the Files app."
                scanning = false
                return
            }
            var found: [Track] = []
            for file in files {
                let path = Self.relativePath(of: file, in: folder)
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate?.timeIntervalSince1970 ?? 0
                if let cached = known[path], cached.modified == modified {
                    found.append(cached)
                } else {
                    found.append(await Self.readTrack(file, path: path, modified: modified))
                }
                scanned += 1
            }
            found.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            tracks = found
            Self.saveCache(found)
            scanning = false
        }
    }

    /// Walks the folder (six levels, hidden files skipped). Nil when the
    /// folder can't be read. Synchronous: a directory enumerator can't be
    /// iterated in an async context.
    nonisolated static func audioFiles(in folder: URL) -> [URL]? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return nil }
        var files: [URL] = []
        while let next = enumerator.nextObject() {
            guard let url = next as? URL else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true {
                if enumerator.level >= maxDepth { enumerator.skipDescendants() }
                continue
            }
            if audioExtensions.contains(url.pathExtension.lowercased()) { files.append(url) }
        }
        return files
    }

    nonisolated static func relativePath(of file: URL, in folder: URL) -> String {
        let base = folder.standardizedFileURL.path
        let full = file.standardizedFileURL.path
        guard full.hasPrefix(base) else { return file.lastPathComponent }
        var relative = String(full.dropFirst(base.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        return relative.isEmpty ? file.lastPathComponent : relative
    }

    /// The source's songFromFile: tags first, then the file name and
    /// "Unknown Artist".
    nonisolated static func readTrack(_ file: URL, path: String, modified: Double) async -> Track {
        let ext = file.pathExtension.lowercased()
        var title = file.deletingPathExtension().lastPathComponent
        var artist = "Unknown Artist"
        var album: String?
        var seconds: Double = 0
        var artwork: String?
        let playable = !unsupportedExtensions.contains(ext)
        if playable {
            let asset = AVURLAsset(url: file)
            if let metadata = try? await asset.load(.commonMetadata) {
                if let value = await string(metadata, .commonIdentifierTitle) { title = value }
                if let value = await string(metadata, .commonIdentifierArtist) { artist = value }
                album = await string(metadata, .commonIdentifierAlbumName)
                if let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first,
                   let data = try? await item.load(.dataValue) {
                    artwork = saveArtwork(data, path: path)
                }
            }
            if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds > 0 {
                seconds = duration.seconds
            }
        }
        return Track(path: path, title: title, artist: artist, album: album, seconds: seconds,
                     artwork: artwork, modified: modified, playable: playable)
    }

    nonisolated private static func string(_ metadata: [AVMetadataItem], _ identifier: AVMetadataIdentifier) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first,
              let value = try? await item.load(.stringValue) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == "<unknown>" ? nil : trimmed
    }

    // MARK: - Artwork / cache

    /// Saves embedded artwork once per file (the source's cacheArtwork),
    /// scaled to 600 px.
    nonisolated private static func saveArtwork(_ data: Data, path: String) -> String? {
        let name = Insecure.SHA1.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
        let target = artworkFolder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return name }
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height, 1)
        let scale = min(1, 600 / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let scaled = image.preparingThumbnail(of: size) ?? image
        guard let jpeg = scaled.jpegData(compressionQuality: 0.85) else { return nil }
        try? FileManager.default.createDirectory(at: artworkFolder, withIntermediateDirectories: true)
        return (try? jpeg.write(to: target)) == nil ? nil : name
    }

    nonisolated static var artworkFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LocalMusicArt")
    }

    nonisolated private static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("local_music_v1.json")
    }

    private static func loadCache() -> [Track] {
        guard let data = try? Data(contentsOf: cacheURL) else { return [] }
        return (try? JSONDecoder().decode([Track].self, from: data)) ?? []
    }

    private static func saveCache(_ tracks: [Track]) {
        guard let data = try? JSONEncoder().encode(tracks) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL)
    }

    // MARK: - Queue items

    /// A queue item (the source's Song with videoId "local:..."): the id
    /// holds the path relative to the folder; the player resolves it.
    func item(for track: Track) -> MusicItem {
        let subtitle = track.album.map { "\(track.artist) • \($0)" } ?? track.artist
        return MusicItem(kind: .song, title: track.title, subtitle: subtitle,
                         thumbnail: track.artwork.map { Self.artworkFolder.appendingPathComponent($0) },
                         videoId: "local:\(track.path)", browseId: nil,
                         duration: track.seconds > 0 ? Self.format(track.seconds) : nil)
    }

    func items(for tracks: [Track]) -> [MusicItem] {
        tracks.filter { $0.playable }.map { item(for: $0) }
    }

    /// The file behind a local queue item, when it is still in the folder.
    func fileURL(for item: MusicItem) -> URL? {
        guard let videoId = item.videoId, videoId.hasPrefix("local:"), let folder = folderURL else { return nil }
        if !accessing { accessing = folder.startAccessingSecurityScopedResource() }
        let url = folder.appendingPathComponent(String(videoId.dropFirst("local:".count)))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The source's formatDuration (h:mm:ss past an hour).
    nonisolated static func format(_ seconds: Double) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    // MARK: - Grouping

    struct TrackGroup: Identifiable, Hashable {
        let title: String
        let subtitle: String
        let artwork: URL?
        let tracks: [Track]
        var id: String { title + "\u{1}" + subtitle }
    }

    /// Artists A to Z, each with its tracks by album then file path.
    var artists: [TrackGroup] {
        let grouped = Dictionary(grouping: tracks) { $0.artist }
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { name in
            let list = (grouped[name] ?? []).sorted { lhs, rhs in
                if (lhs.album ?? "") != (rhs.album ?? "") { return (lhs.album ?? "") < (rhs.album ?? "") }
                return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
            }
            let albumCount = Set(list.compactMap { $0.album }).count
            let trackText = list.count == 1 ? "1 track" : "\(list.count) tracks"
            let albumText = albumCount == 1 ? "1 album" : "\(albumCount) albums"
            let subtitle = albumCount > 0 ? "\(albumText) · \(trackText)" : trackText
            return TrackGroup(title: name, subtitle: subtitle, artwork: artworkURL(list), tracks: list)
        }
    }

    /// Albums A to Z (tracks without an album tag are left out), tracks in
    /// file order, which follows the track numbers in most libraries.
    var albums: [TrackGroup] {
        let tagged = tracks.filter { $0.album != nil }
        let grouped = Dictionary(grouping: tagged) { $0.album ?? "" }
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { name in
            let list = (grouped[name] ?? []).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            let artistNames = Set(list.map { $0.artist })
            let artist = artistNames.count == 1 ? (artistNames.first ?? "") : "Various artists"
            return TrackGroup(title: name, subtitle: artist, artwork: artworkURL(list), tracks: list)
        }
    }

    private func artworkURL(_ list: [Track]) -> URL? {
        list.first { $0.artwork != nil }?.artwork.map { Self.artworkFolder.appendingPathComponent($0) }
    }
}

extension MusicItem {
    var isLocalFile: Bool { videoId?.hasPrefix("local:") ?? false }
}
