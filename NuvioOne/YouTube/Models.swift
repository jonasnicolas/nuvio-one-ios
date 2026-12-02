import Foundation

/// A video row item, mapped from any of YouTube's video renderers
/// (videoRenderer, compactVideoRenderer, gridVideoRenderer).
struct VideoItem: Identifiable, Hashable {
    let id: String
    let title: String
    let channel: String?
    let thumbnailURL: URL?
    let durationText: String?
    let viewCountText: String?
    let isLive: Bool
}

/// One titled row of videos (a TV shelfRenderer), mirroring the source's
/// ShelfSectionMediaGroup.
struct VideoShelf: Identifiable, Hashable {
    let title: String
    let items: [VideoItem]
    var id: String { title + (items.first?.id ?? "") }
}

/// The parts of the InnerTube /player response the port consumes.
/// Mirrors YouTubeMediaItemFormatInfo in the source.
struct PlayerResponse: Decodable {
    struct Playability: Decodable {
        let status: String
        let reason: String?
    }

    struct VideoDetails: Decodable {
        let videoId: String
        let title: String
        let author: String?
        let lengthSeconds: String?
        let viewCount: String?
        let shortDescription: String?
    }

    struct Format: Decodable {
        let itag: Int
        let url: String?
        let signatureCipher: String?
        let mimeType: String?
        let width: Int?
        let height: Int?
        let bitrate: Int?
        let audioQuality: String?
    }

    struct StreamingData: Decodable {
        let formats: [Format]?
        let adaptiveFormats: [Format]?
        let hlsManifestUrl: String?
        let expiresInSeconds: String?
    }

    let playabilityStatus: Playability?
    let videoDetails: VideoDetails?
    let streamingData: StreamingData?
    /// The user agent of the client that produced this response; stream
    /// requests reuse it. Never present in the JSON, so it decodes as nil.
    var servedByUserAgent: String? = nil
}
