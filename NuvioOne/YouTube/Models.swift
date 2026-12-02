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

/// One caption track (captionTracks[] in the player response). Every field
/// is optional so an unexpected caption shape can never break decoding of
/// the playable response.
struct CaptionTrack: Decodable, Hashable {
    struct Name: Decodable, Hashable {
        struct Run: Decodable, Hashable { let text: String? }
        let simpleText: String?
        let runs: [Run]?
    }

    let baseUrl: String?
    let languageCode: String?
    let kind: String?
    let name: Name?

    /// kind == "asr" marks auto-generated captions (the source's rule).
    var isAuto: Bool { kind == "asr" }
    var baseLanguage: String? { languageCode?.split(separator: "-").first.map(String.init) }
    var label: String {
        name?.simpleText ?? name?.runs?.compactMap(\.text).joined() ?? languageCode ?? "Captions"
    }
}

struct Captions: Decodable {
    struct Renderer: Decodable { let captionTracks: [CaptionTrack]? }
    let playerCaptionsTracklistRenderer: Renderer?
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
    let captions: Captions?
    /// The user agent of the client that produced this response; stream
    /// requests reuse it. Never present in the JSON, so it decodes as nil.
    var servedByUserAgent: String? = nil
}

extension PlayerResponse {
    var captionTracks: [CaptionTrack] {
        (captions?.playerCaptionsTracklistRenderer?.captionTracks ?? []).filter { $0.baseUrl != nil }
    }
}

/// What plays after a video: YouTube's autoplay pick and the suggestions
/// (TV /next: singleColumnWatchNextResults.autoplay + .pivot).
struct UpNextInfo {
    let autoplay: VideoItem?
    let suggestions: [VideoItem]
}
