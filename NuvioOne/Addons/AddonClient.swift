import Foundation

/// Requests to Stremio addons, with the source's URL shapes
/// (CatalogRepositoryImpl.kt, MetaRepositoryImpl.kt, StreamRepositoryImpl.kt).
enum AddonClient {
    /// One page of a catalog.
    /// No extras: /catalog/{type}/{id}.json (or /skip={n}.json when skip > 0).
    /// With extras: /catalog/{type}/{id}/{k=v&k=v}.json, values encoded with
    /// spaces as %20, skip appended when > 0.
    static func catalog(_ catalog: AddonCatalog, addon: InstalledAddon,
                        extras: [(String, String)] = [], skip: Int = 0) async -> [MetaPreview] {
        var pairs = extras
        if skip > 0 && !pairs.contains(where: { $0.0 == "skip" }) { pairs.append(("skip", String(skip))) }
        var path = "catalog/\(segment(catalog.type))/\(segment(catalog.id))"
        if !pairs.isEmpty {
            path += "/" + pairs.map { "\($0.0)=\(extraValue($0.1))" }.joined(separator: "&")
        }
        guard let url = addon.url(path: path),
              let json = await fetchJSON(url) as? [String: Any],
              let metas = json["metas"] as? [[String: Any]]
        else { return [] }
        var seen = Set<String>()
        return metas.compactMap { MetaPreview(json: $0, fallbackType: catalog.type) }
            .filter { seen.insert($0.id).inserted }
    }

    /// /meta/{type}/{id}.json from the first enabled addon whose `meta`
    /// resource matches type and id prefix, in addon order.
    static func meta(type: String, id: String, addons: [InstalledAddon]) async -> MetaDetail? {
        let metaType = type == "tv" ? "series" : type
        for addon in addons where addon.manifest?.supports(resource: "meta", type: metaType, id: id) == true {
            guard let url = addon.url(path: "meta/\(segment(metaType))/\(segment(id))"),
                  let json = await fetchJSON(url) as? [String: Any],
                  let meta = json["meta"] as? [String: Any],
                  let detail = MetaDetail(json: meta, fallbackType: metaType)
            else { continue }
            return detail
        }
        return nil
    }

    /// /stream/{type}/{videoId}.json from one addon (series ids look like
    /// tt123:1:5).
    static func streams(type: String, videoId: String, addon: InstalledAddon) async -> [AddonStream] {
        guard let url = addon.url(path: "stream/\(segment(type))/\(segment(videoId))"),
              let json = await fetchJSON(url) as? [String: Any],
              let list = json["streams"] as? [[String: Any]]
        else { return [] }
        let name = addon.displayName
        return list.compactMap { AddonStream(json: $0, addonName: name) }
    }

    static func fetchData(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let started = Date()
        let result = try? await URLSession.shared.data(for: request)
        // Developer options > Network logging (host and status only).
        DebugLog.shared.network(url, status: (result?.1 as? HTTPURLResponse)?.statusCode ?? 0, started: started)
        guard let result,
              let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else { return nil }
        return result.0
    }

    static func fetchJSON(_ url: URL) async -> Any? {
        guard let data = await fetchData(url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func segment(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func extraValue(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
