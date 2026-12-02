import Foundation

struct ResolvedStream {
    let url: URL
    let isHLS: Bool
    let label: String
    /// User agent of the InnerTube client that minted the URL; the player
    /// sends it on stream requests, as the source's extractors do.
    let userAgent: String?
}

/// Turns a player response into something AVPlayer can play, in the
/// source's preference order:
/// 1. The HLS manifest (the VISIONOS client returns one for VOD and live;
///    AVPlayer native). The source plays VOD through a generated DASH
///    manifest instead; AVPlayer cannot play DASH, so HLS is the iOS path.
/// 2. The best progressive (muxed) format with a direct URL, with a
///    best-effort nsig rewrite of its `n` parameter.
/// Adaptive-only responses need a generated DASH manifest (the source
/// builds one in YouTubeMpdServer); that is P1 follow-up work and this
/// resolver reports nil for them rather than guessing.
final class StreamResolver {
    private let solver = NSigSolver()

    func resolve(_ response: PlayerResponse) async -> ResolvedStream? {
        guard let data = response.streamingData else { return nil }

        if let hls = data.hlsManifestUrl, let url = URL(string: hls) {
            return ResolvedStream(url: url, isHLS: true, label: "HLS", userAgent: response.servedByUserAgent)
        }

        let progressive = (data.formats ?? [])
            .filter { $0.url != nil }
            .sorted { ($0.height ?? 0) > ($1.height ?? 0) }
        guard let best = progressive.first, let raw = best.url else { return nil }

        var final = raw
        if let solved = await solver.solveNParam(in: raw) {
            final = solved
        }
        guard let url = URL(string: final) else { return nil }
        let label = best.height.map { "\($0)p" } ?? "Progressive"
        return ResolvedStream(url: url, isHLS: false, label: label, userAgent: response.servedByUserAgent)
    }
}
