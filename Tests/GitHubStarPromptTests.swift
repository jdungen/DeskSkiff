import Foundation
import XCTest

final class GitHubStarPromptTests: XCTestCase {
    @MainActor
    private func withPreferences(_ test: (UserDefaults) -> Void) throws {
        let domain = "DeskSkiff.StarTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        test(defaults)
    }

    func testOnlyFirstLivePlaybackPerViewerCounts() {
        var sample = ViewerPlayback()
        XCTAssertFalse(sample.recordFirstPlayback(playing: true, sample: true))
        XCTAssertFalse(sample.recorded)
        var viewer = ViewerPlayback()
        XCTAssertFalse(viewer.recordFirstPlayback(playing: false, sample: false))
        XCTAssertTrue(viewer.recordFirstPlayback(playing: true, sample: false))
        XCTAssertTrue(viewer.recorded)
        for playing in [true, false, true] {
            XCTAssertFalse(viewer.recordFirstPlayback(playing: playing, sample: false))
        }
        var next = ViewerPlayback()
        XCTAssertTrue(next.recordFirstPlayback(playing: true, sample: false))
    }

    @MainActor
    func testFifthSessionWaitsForAboutAndSurvivesRelaunch() throws {
        try withPreferences { defaults in
            let first = GitHubStarPrompt(defaults: defaults)
            for _ in 0..<4 {
                first.recordSession()
                first.showInAboutIfDue()
                XCTAssertFalse(first.visible)
            }
            let next = GitHubStarPrompt(defaults: defaults)
            next.recordSession()
            XCTAssertFalse(next.visible)
            let relaunched = GitHubStarPrompt(defaults: defaults)
            relaunched.showInAboutIfDue()
            XCTAssertTrue(relaunched.visible)
            relaunched.dismiss()
            for _ in 0..<8 { relaunched.recordSession() }
            relaunched.showInAboutIfDue()
            XCTAssertFalse(relaunched.visible)
            let later = GitHubStarPrompt(defaults: defaults)
            later.showInAboutIfDue()
            XCTAssertFalse(later.visible)
        }
    }

    @MainActor
    func testVisitingRepositoryFromMenuBeforeThresholdSuppressesNote() throws {
        try withPreferences { defaults in
            let prompt = GitHubStarPrompt(defaults: defaults)
            var opened: [URL] = []
            prompt.requestStar { opened.append($0) }
            XCTAssertEqual(opened.map { $0.absoluteString }, ["https://github.com/omarshahine/DeskSkiff"])
            let later = GitHubStarPrompt(defaults: defaults)
            for _ in 0..<10 { later.recordSession() }
            later.showInAboutIfDue()
            XCTAssertFalse(later.visible)
        }
    }

    @MainActor
    func testOpeningFromNoteOrClosingWindowConsumesIt() throws {
        try withPreferences { defaults in
            let prompt = GitHubStarPrompt(defaults: defaults)
            for _ in 0..<8 { prompt.recordSession() }
            prompt.showInAboutIfDue()
            XCTAssertTrue(prompt.visible)
            let reopened = GitHubStarPrompt(defaults: defaults)
            reopened.showInAboutIfDue()
            XCTAssertFalse(reopened.visible)
            var requests = 0
            prompt.requestStar { _ in requests += 1 }
            XCTAssertEqual(requests, 1)
            XCTAssertFalse(prompt.visible)
        }
    }
}
