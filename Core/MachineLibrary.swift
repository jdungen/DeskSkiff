import AppKit
import Observation

enum CollectionFilter: Hashable {
    case all, favorites, recent, sessions, site(String)
}

// The only stored machine identifiers are [site, name]. No links, page IDs
// or screen data are persisted. A bookmark cannot initiate a connection.
@MainActor @Observable
final class MachineLibrary {
    static let remembered = MachineLibrary(defaults: .standard)
    static let ephemeral = MachineLibrary()
    #if DESKSKIFF_SAMPLE
    static let sample = MachineLibrary()
    #endif

    private let defaults: UserDefaults?
    private(set) var favorites: Set<Desktop.ID>
    private(set) var recent: [Desktop.ID]
    private var viewers: [Viewer] = []

    private struct Viewer {
        let item: Desktop
        weak var window: NSWindow?
    }

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        favorites = Set(defaults?.array(forKey: "gallery.favorites") as? [Desktop.ID] ?? [])
        recent = defaults?.array(forKey: "gallery.recent") as? [Desktop.ID] ?? []
    }

    func toggleFavorite(_ item: Desktop) {
        if !favorites.insert(item.id).inserted { favorites.remove(item.id) }
        defaults?.set(Array(favorites), forKey: "gallery.favorites")
    }

    func record(_ item: Desktop) {
        recent.removeAll { $0 == item.id }
        recent.insert(item.id, at: 0)
        recent = Array(recent.prefix(20))
        defaults?.set(recent, forKey: "gallery.recent")
    }

    func clearRecent() {
        recent = []
        defaults?.removeObject(forKey: "gallery.recent")
    }

    func register(_ window: NSWindow, for item: Desktop) {
        viewers.removeAll { $0.window == nil || $0.window === window }
        viewers.append(Viewer(item: item, window: window))
    }

    func unregister(_ window: NSWindow) {
        viewers.removeAll { $0.window == nil || $0.window === window }
    }

    func hasWindow(_ item: Desktop) -> Bool {
        viewers.contains { $0.item.id == item.id && $0.window != nil }
    }

    @discardableResult
    func showWindow(_ item: Desktop) -> Bool {
        guard let window = viewers.last(where: { $0.item.id == item.id && $0.window != nil })?.window else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func machines(_ cards: [Desktop]) -> [Desktop] {
        var result = cards
        var seen = Set(cards.map(\.id))
        for viewer in viewers where viewer.window != nil && seen.insert(viewer.item.id).inserted {
            result.append(viewer.item)
        }
        return result.sorted {
            let byName = $0.name.localizedStandardCompare($1.name)
            return byName == .orderedSame ? $0.site.localizedStandardCompare($1.site) == .orderedAscending
                : byName == .orderedAscending
        }
    }

    func filtered(_ items: [Desktop], by filter: CollectionFilter, query: String = "") -> [Desktop] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = items.filter { needle.isEmpty || $0.name.localizedCaseInsensitiveContains(needle) ||
            $0.site.localizedCaseInsensitiveContains(needle) }
        switch filter {
        case .all: return matches
        case .favorites: return matches.filter { favorites.contains($0.id) }
        case .recent: return recent.compactMap { key in matches.first { $0.id == key } }
        case .sessions: return matches.filter { hasWindow($0) }
        case .site(let site): return matches.filter { $0.site == site }
        }
    }
}
