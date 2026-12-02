import Foundation

/// SponsorBlock as the source uses it (mediaservicecore block/ +
/// youtube/YouTubeSponsorBlock.kt): GET /api/skipSegments by videoID with a
/// JSON array of categories, keep only "skip" segments sorted by start.
enum SponsorBlock {
    struct Segment {
        let start: Double
        let end: Double
        let category: String
    }

    static func segments(videoId: String, categories: [String]) async -> [Segment] {
        guard !categories.isEmpty else { return [] }
        let list = "[" + categories.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments")!
        components.queryItems = [
            URLQueryItem(name: "videoID", value: videoId),
            URLQueryItem(name: "categories", value: list),
        ]
        guard let url = components.url,
              let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let array = try? JSONSerialization.jsonObject(with: result.0) as? [[String: Any]]
        else { return [] }

        return array.compactMap { entry -> Segment? in
            let action = entry["actionType"] as? String
            guard action == nil || action == "skip",
                  let bounds = entry["segment"] as? [Double], bounds.count == 2,
                  bounds[1] > bounds[0]
            else { return nil }
            return Segment(start: bounds[0], end: bounds[1],
                           category: entry["category"] as? String ?? "")
        }
        .sorted { $0.start < $1.start }
    }
}
