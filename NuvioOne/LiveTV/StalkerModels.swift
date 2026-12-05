import Foundation

// Stalker portal (MAG / Ministra middleware), ported from the source's
// com.nuvio.stalker package (StalkerModels.kt). Only the Live TV part is
// used here: movies and series (On Demand) are not ported.

/// Provider-issued identity (StalkerConfig). Session tokens are never
/// persisted here; the whole value lives in the Keychain with the source.
struct StalkerConfig: Codable, Hashable, CustomStringConvertible {
    var portalUrl: String
    var mac: String
    var username: String = ""
    var password: String = ""
    var serialNumber: String = ""
    var deviceId: String = ""
    var deviceId2: String = ""
    var signature: String = ""
    var timezone: String = "UTC"
    var language: String = "en"

    var description: String { "StalkerConfig(<redacted>)" }

    enum CodingKeys: String, CodingKey {
        case portalUrl, mac, username, password, serialNumber, deviceId, deviceId2, signature, timezone, language
    }
}

extension StalkerConfig {
    /// StalkerConfig.fromJson: missing fields fall back to their defaults and
    /// decoding never throws, so one malformed source can't erase the others
    /// (the client rejects an unusable config with INVALID_CONFIG instead).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys, _ fallback: String = "") -> String {
            (try? container.decodeIfPresent(String.self, forKey: key)) ?? fallback
        }
        self.init(portalUrl: text(.portalUrl), mac: text(.mac), username: text(.username),
                  password: text(.password), serialNumber: text(.serialNumber), deviceId: text(.deviceId),
                  deviceId2: text(.deviceId2), signature: text(.signature),
                  timezone: text(.timezone, "UTC"), language: text(.language, "en"))
    }
}

/// StalkerContentKind.
enum StalkerContentKind: String, Codable, Hashable {
    case live, vod, series, archive
}

/// Stable cache locator (StalkerStreamRef): never a resolved temporary URL
/// or a bearer token. Stored with the cached channel list.
struct StalkerStreamRef: Codable, Hashable, CustomStringConvertible {
    var kind: StalkerContentKind
    var providerId: String
    var command: String
    var seriesSelector: String? = nil
    var programId: String? = nil
    var useHttpTmpLink: Bool? = nil
    var useLoadBalancing: Bool? = nil
    var movieId: String? = nil
    var seasonId: String? = nil
    var hasFiles: Bool = false

    var description: String { "StalkerStreamRef(kind=\(kind.rawValue), <redacted>)" }
}

struct StalkerGroup: Hashable, Sendable {
    let id: String
    let name: String
}

struct StalkerChannel: Hashable, Sendable {
    let id: String
    let name: String
    let stream: StalkerStreamRef
    let number: String?
    let logo: URL?
    let groupId: String?
    let epgId: String?
    let archiveEnabled: Bool
    let archiveDays: Int
}

struct StalkerProgramme: Hashable, Sendable {
    let channelId: String
    let id: String
    let title: String
    let startMillis: Int64
    let stopMillis: Int64
    let description: String?
    let category: String?
    let archiveAvailable: Bool
    /// Actual archive-eligible provider ID; never a generated display key.
    let archiveProgramId: String?
}

/// Only recognized programme fields (StalkerGuideRow).
struct StalkerGuideRow {
    var channelId: String?
    var id: String?
    var title: String?
    var startTimestamp: String?
    var stopTimestamp: String?
    var start: String?
    var stop: String?
    var description: String?
    var category: String?
    var archive: Bool?
}

/// Generic playback never receives a portal bearer token or MAC cookie.
struct StalkerResolvedStream: Sendable, CustomStringConvertible {
    let url: String
    var headers: [String: String] = [:]
    var description: String { "StalkerResolvedStream(<redacted>)" }
}

/// StalkerError + StalkerException: the messages deliberately contain no
/// server text, URLs, identifiers or response bodies.
enum StalkerError: String, Error, LocalizedError, Sendable {
    case invalidConfig, network, invalidResponse, authenticationRequired, accountBlocked
    case deviceAuthRequired, authenticationFailed, unsupported, ambiguousMediaFiles, paginationFailed
    case tooLarge, staleSession, linkUnavailable, guideTimezoneUnsupported

    var errorDescription: String? {
        switch self {
        case .invalidConfig: return "Check the Stalker portal address and provider-issued identity."
        case .network: return "The Stalker portal could not be reached."
        case .invalidResponse: return "The Stalker portal returned an invalid response."
        case .authenticationRequired: return "This portal requires a provider-issued username and password."
        case .accountBlocked: return "The provider has blocked or disabled this Stalker account."
        case .deviceAuthRequired: return "This portal requires additional provider-issued device credentials."
        case .authenticationFailed: return "The Stalker portal rejected the account credentials."
        case .unsupported: return "This Stalker portal does not support the requested operation."
        case .ambiguousMediaFiles: return "This movie contains multiple provider files. Selecting or combining these files is not supported yet."
        case .paginationFailed: return "The portal did not return a complete, consistent catalogue."
        case .tooLarge: return "The portal response exceeds the safe import limit."
        case .staleSession: return "The Stalker source changed while the request was running."
        case .linkUnavailable: return "The provider did not return a playable stream link."
        case .guideTimezoneUnsupported: return "The guide needs a supported provider time zone."
        }
    }
}

/// StalkerLimits. The guide cap is lower than the source's 50 M because
/// this port decodes the guide in memory instead of streaming it.
struct StalkerLimits: Sendable {
    var maxPages = 10_000
    var maxItems = 500_000
    var maxResponseBytes = 32 * 1024 * 1024
    var maxGuideProgrammes = 2_000_000
    var maxGuideHours = 24 * 31
}
