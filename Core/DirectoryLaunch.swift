import Foundation

// Only explicit menu requests are restored by SwiftUI. A regular window always
// checks the current preference, including when the user has opted out since quit.
enum WindowRequest: String, Codable {
    case welcome, sample
}

enum DirectoryLaunch {
    static let rememberKey = "rememberSiteManager"

    case welcome, remembered, sample

    init(request: WindowRequest?, defaults: UserDefaults = .standard) {
        switch request {
        case .welcome: self = .welcome
        case .sample: self = .sample
        case nil: self = defaults.bool(forKey: Self.rememberKey) ? .remembered : .welcome
        }
    }

    @MainActor
    func makeBrowser() -> Browser? {
        switch self {
        case .welcome: nil
        case .remembered: Browser(sample: false, remember: true)
        case .sample: Browser(sample: true)
        }
    }
}
