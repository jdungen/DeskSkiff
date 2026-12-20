import Foundation
import Observation

/// Count only the first confirmed playback in a real, selected viewer.
/// Reconnecting the stream in the same window keeps the existing record.
struct ViewerPlayback {
    private(set) var recorded = false

    mutating func recordFirstPlayback(playing: Bool, sample: Bool) -> Bool {
        guard playing, !sample, !recorded else { return false }
        recorded = true
        return true
    }
}

@MainActor @Observable
final class GitHubStarPrompt {
    static let shared = GitHubStarPrompt(defaults: .standard)
    static let repository = URL(string: "https://github.com/omarshahine/DeskSkiff")!
    private static let countKey = "githubStarPrompt.useCount"
    private static let consumedKey = "githubStarPrompt.consumed"
    private static let threshold = 5

    private let defaults: UserDefaults
    private(set) var visible = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func recordSession() {
        let count = max(0, defaults.integer(forKey: Self.countKey))
        guard !defaults.bool(forKey: Self.consumedKey), count < Self.threshold else { return }
        defaults.set(count + 1, forKey: Self.countKey)
    }

    // Only the active About window can present the note. Never open a window here.
    func showInAboutIfDue() {
        guard !defaults.bool(forKey: Self.consumedKey),
              defaults.integer(forKey: Self.countKey) >= Self.threshold else { return }
        defaults.set(true, forKey: Self.consumedKey)
        visible = true
    }

    func dismiss() {
        visible = false
    }

    func requestStar(open: (URL) -> Void) {
        defaults.set(true, forKey: Self.consumedKey)
        dismiss()
        open(Self.repository)
    }
}
