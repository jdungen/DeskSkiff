import Foundation
import XCTest

final class UpdaterTests: XCTestCase {
    // Synthetic bytes for format checks only. No network, Sparkle process or signing material.
    private let key = Data((0..<32).map { UInt8($0) }).base64EncodedString()
    private let feed = "https://updates.deskskiff.app/appcast.xml"

    func testRequiresBothNativeEntries() {
        XCTAssertFalse(UpdateConfiguration.isConfigured(nil))
        XCTAssertFalse(UpdateConfiguration.isConfigured([:]))
        XCTAssertFalse(UpdateConfiguration.isConfigured(["SUFeedURL": feed]))
        XCTAssertFalse(UpdateConfiguration.isConfigured(["SUPublicEDKey": key]))
        XCTAssertFalse(UpdateConfiguration.isConfigured(["SUFeedURL": true, "SUPublicEDKey": key]))
        XCTAssertTrue(UpdateConfiguration.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": key]))
    }

    func testRejectsInvalidAndPlaceholderFeeds() {
        for invalid in ["", " ", "http://updates.deskskiff.app/feed", "https:///feed",
                        "https://user@updates.deskskiff.app/feed", "https://updates.deskskiff.app:70000",
                        "https://example.com/feed", "https://cdn.example.net/feed", "https://updates.invalid/feed",
                        "https://updates.deskskiff.app/$(APPCAST)", "https://placeholder.app/feed",
                        "https://bad..host/feed", "https://updates.deskskiff.app/bad path"] {
            XCTAssertFalse(UpdateConfiguration.isConfigured(["SUFeedURL": invalid, "SUPublicEDKey": key]), invalid)
        }
    }

    func testRejectsInvalidAndPlaceholderKeys() {
        let invalid = ["", "   ", "REPLACE_ME", "$(SPARKLE_PUBLIC_KEY)", "not-base64!",
                       Data(repeating: 0, count: 32).base64EncodedString(),
                       Data(repeating: 17, count: 32).base64EncodedString(),
                       String(key.dropLast()), key + " ",
                       Data((0..<31).map { UInt8($0) }).base64EncodedString(),
                       Data((0..<33).map { UInt8($0) }).base64EncodedString()]
        for value in invalid {
            XCTAssertFalse(UpdateConfiguration.isConfigured(["SUFeedURL": feed, "SUPublicEDKey": value]))
        }
    }
}
