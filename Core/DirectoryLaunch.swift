import Foundation

// SwiftUI can restore an explicit menu request. A regular window checks the
// current preference, including when the user has opted out since quit.
enum WindowRequest: String, Codable {
    case welcome
    #if DEBUG
    case sample
    #endif

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        // A window saved by another configuration must never turn into a live request.
        self = Self(rawValue: value) ?? .welcome
    }
}

enum DirectoryLaunch {
    static let rememberKey = "rememberSiteManager"

    case pending, welcome, restoring, active

    // Resolve once. Changing the preference on Welcome must never start a session.
    @MainActor
    mutating func begin(request: WindowRequest?, defaults: UserDefaults = .standard) -> Browser? {
        guard self == .pending else { return nil }
        #if DEBUG
        if request == .sample {
            self = .active
            return Browser(sample: true)
        }
        #endif
        guard request == nil, defaults.bool(forKey: Self.rememberKey) else {
            self = .welcome
            return nil
        }
        self = .restoring
        return Browser(sample: false, remember: true)
    }
}
