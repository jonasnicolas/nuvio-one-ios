import Combine
import Foundation

/// One saved title (the source's SavedLibraryItem, local mode).
struct LibraryItem: Codable, Identifiable, Hashable {
    let id: String
    let type: String
    let name: String
    let poster: String?
    let background: String?
    let logo: String?
    let description: String?
    let releaseInfo: String?
    let imdbRating: String?
    let genres: [String]
    let addedAt: Date

    var key: String { "\(type)|\(id)" }

    /// The first 4-digit year in releaseInfo (the source's extractYear).
    var year: String? {
        guard let releaseInfo, let range = releaseInfo.range(of: #"\d{4}"#, options: .regularExpression) else { return nil }
        return String(releaseInfo[range])
    }

    var preview: MetaPreview? {
        var json: [String: Any] = ["id": id, "type": type, "name": name, "genres": genres]
        json["poster"] = poster
        json["background"] = background
        json["logo"] = logo
        json["description"] = description
        json["releaseInfo"] = releaseInfo
        json["imdbRating"] = imdbRating
        return MetaPreview(json: json)
    }

    init(preview: MetaPreview, addedAt: Date = Date()) {
        id = preview.id
        type = preview.type
        name = preview.name
        poster = preview.poster?.absoluteString
        background = preview.background?.absoluteString
        logo = preview.logo?.absoluteString
        description = preview.description
        releaseInfo = preview.releaseInfo
        imdbRating = preview.imdbRating
        genres = preview.genres
        self.addedAt = addedAt
    }

    init(id: String, type: String, name: String, poster: String?, background: String?, logo: String?,
         description: String?, releaseInfo: String?, imdbRating: String?, genres: [String], addedAt: Date) {
        self.id = id
        self.type = type
        self.name = name
        self.poster = poster
        self.background = background
        self.logo = logo
        self.description = description
        self.releaseInfo = releaseInfo
        self.imdbRating = imdbRating
        self.genres = genres
        self.addedAt = addedAt
    }
}

/// The local library (the source's LibraryPreferences + LibraryRepository
/// in LOCAL mode): saved titles keyed by type + id, with the time added.
/// Details "Add to library" toggles membership; the Library screen lists
/// them. Follows the Homeyo account through CloudSync (library_items).
@MainActor
final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var items: [LibraryItem] = []

    private let defaults = UserDefaults.standard
    private let storeKey = "library.items.v1"

    private init() {
        if let data = defaults.data(forKey: storeKey),
           let decoded = try? JSONDecoder().decode([LibraryItem].self, from: data) {
            items = decoded
        }
    }

    func contains(id: String, type: String) -> Bool {
        items.contains { $0.id == id && $0.type == type }
    }

    /// Adds or removes; returns true when the title is now in the library.
    @discardableResult
    func toggle(_ preview: MetaPreview) -> Bool {
        if let existing = items.first(where: { $0.id == preview.id && $0.type == preview.type }) {
            remove(existing)
            return false
        }
        let item = LibraryItem(preview: preview)
        items.append(item)
        save()
        CloudSync.shared.pushLibrary([item])
        return true
    }

    func remove(_ item: LibraryItem) {
        items.removeAll { $0.key == item.key }
        save()
        CloudSync.shared.deleteLibrary(item)
    }

    /// Merges the account's items (union by type + id, the earlier
    /// addedAt kept); returns the local items the account doesn't have.
    func merge(_ remote: [LibraryItem]) -> [LibraryItem] {
        var byKey: [String: LibraryItem] = [:]
        for item in items { byKey[item.key] = item }
        let remoteKeys = Set(remote.map(\.key))
        for item in remote {
            if let local = byKey[item.key], local.addedAt <= item.addedAt { continue }
            byKey[item.key] = item
        }
        items = byKey.values.sorted { $0.addedAt < $1.addedAt }
        save()
        return items.filter { !remoteKeys.contains($0.key) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: storeKey) }
    }
}
