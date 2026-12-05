import Combine
import SwiftUI

/// Home catalog order and visibility, plus the This Week switch
/// (data/local/LayoutPreferenceDataStore.kt: homeCatalogOrderKeys,
/// disabledHomeCatalogKeys; ui/screens/addon/CatalogOrderViewModel.kt).
/// Keys are `AddonCatalog.key` (addon URL | type | id). A catalog missing
/// from the saved order goes after the saved ones in addon order, as
/// buildOrderedCatalogItems does, so a new addon's rows show up at the end.
/// Synced to the Homeyo account through CloudSync (home_catalog_settings,
/// migration 20261206000000; the source pushes the same through
/// core/sync/HomeCatalogSettingsSyncService.kt).
@MainActor
final class HomeLayoutSettings: ObservableObject {
    static let shared = HomeLayoutSettings()

    @Published private(set) var orderKeys: [String]
    @Published private(set) var disabledKeys: Set<String>
    /// "This Week" row on Home (default on).
    @Published private(set) var showThisWeek: Bool
    /// When this device last changed any of the above (nil = never), so a
    /// sign-in knows whether the account's copy is newer.
    private(set) var updatedAt: Date?

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let order = "home.catalog_order_keys"
        static let disabled = "home.disabled_catalog_keys"
        static let thisWeek = "home.show_this_week"
        static let updatedAt = "home.layout_updated_at"
    }

    private init() {
        // A local: `self.defaults` can't be read before every stored
        // property is set.
        let defaults = UserDefaults.standard
        orderKeys = defaults.stringArray(forKey: Keys.order) ?? []
        disabledKeys = Set(defaults.stringArray(forKey: Keys.disabled) ?? [])
        showThisWeek = defaults.object(forKey: Keys.thisWeek) as? Bool ?? true
        updatedAt = defaults.object(forKey: Keys.updatedAt) as? Date
    }

    /// Every catalog Home can show (`showsOnHome`) from the enabled addons,
    /// once each, in addon order.
    static func eligibleCatalogs(from addons: [InstalledAddon]) -> [AddonCatalog] {
        var seen = Set<String>()
        var result: [AddonCatalog] = []
        for addon in addons {
            for catalog in addon.manifest?.catalogs ?? [] where catalog.showsOnHome {
                if seen.insert(catalog.key).inserted { result.append(catalog) }
            }
        }
        return result
    }

    /// The catalogs in the saved order (saved keys first, the rest after in
    /// addon order).
    func ordered(_ catalogs: [AddonCatalog]) -> [AddonCatalog] {
        var byKey: [String: AddonCatalog] = [:]
        for catalog in catalogs { byKey[catalog.key] = catalog }
        var seen = Set<String>()
        var result: [AddonCatalog] = []
        for key in orderKeys {
            if let catalog = byKey[key], seen.insert(key).inserted { result.append(catalog) }
        }
        for catalog in catalogs where seen.insert(catalog.key).inserted {
            result.append(catalog)
        }
        return result
    }

    /// The rows Home shows: ordered, without the disabled ones.
    func homeCatalogs(_ catalogs: [AddonCatalog]) -> [AddonCatalog] {
        ordered(catalogs).filter { !disabledKeys.contains($0.key) }
    }

    func isEnabled(_ catalog: AddonCatalog) -> Bool {
        !disabledKeys.contains(catalog.key)
    }

    /// toggleCatalogEnabled.
    func setEnabled(_ catalog: AddonCatalog, _ enabled: Bool) {
        if enabled { disabledKeys.remove(catalog.key) } else { disabledKeys.insert(catalog.key) }
        changed()
    }

    /// Drag to reorder on the settings list (confirmMove): `current` is the
    /// list as shown, so catalogs of addons that are off keep their saved
    /// place after the visible ones.
    func move(_ current: [AddonCatalog], from source: IndexSet, to destination: Int) {
        var keys = current.map(\.key)
        keys.move(fromOffsets: source, toOffset: destination)
        let shown = Set(keys)
        orderKeys = keys + orderKeys.filter { !shown.contains($0) }
        changed()
    }

    /// Back to addon order with every catalog on.
    func reset() {
        orderKeys = []
        disabledKeys = []
        changed()
    }

    func setShowThisWeek(_ show: Bool) {
        showThisWeek = show
        changed()
    }

    /// Takes the account's settings (CloudSync, on sign-in).
    func adopt(order: [String], disabled: [String], showThisWeek: Bool, updatedAt: Date) {
        orderKeys = order
        disabledKeys = Set(disabled)
        self.showThisWeek = showThisWeek
        self.updatedAt = updatedAt
        persist()
    }

    private func changed() {
        updatedAt = Date()
        persist()
        CloudSync.shared.pushHomeLayout(order: orderKeys, disabled: disabledKeys.sorted(),
                                        showThisWeek: showThisWeek, updatedAt: updatedAt ?? Date())
    }

    private func persist() {
        defaults.set(orderKeys, forKey: Keys.order)
        defaults.set(disabledKeys.sorted(), forKey: Keys.disabled)
        defaults.set(showThisWeek, forKey: Keys.thisWeek)
        defaults.set(updatedAt, forKey: Keys.updatedAt)
    }
}
