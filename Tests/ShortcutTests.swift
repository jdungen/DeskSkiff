import AppKit
import XCTest

final class ShortcutTests: XCTestCase {
    // These are values for the predicate only. No event enters the application event queue.
    @MainActor
    private func matches(_ modifiers: NSEvent.ModifierFlags, letter: String = "v",
                         type: NSEvent.EventType = .keyDown) throws -> Bool {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter,
            isARepeat: false, keyCode: 9
        ))
        return ViewerWindow.isPaste(event)
    }

    @MainActor
    func testCommandVWorksWithOrWithoutCapsLock() throws {
        XCTAssertTrue(try matches(.command))
        XCTAssertTrue(try matches([.command, .capsLock], letter: "V"))
    }

    @MainActor
    func testOtherShortcutsAndKeyUpPassThrough() throws {
        XCTAssertFalse(try matches(.command, type: .keyUp))
        XCTAssertFalse(try matches(.command, letter: "c"))
        XCTAssertFalse(try matches([]))
        XCTAssertFalse(try matches(.control))
        let extraFlags: [NSEvent.ModifierFlags] = [.shift, .option, .control, .function]
        for flag in extraFlags {
            XCTAssertFalse(try matches([.command, flag]), "Unexpected modifier accepted: \(flag)")
        }
    }

    @MainActor
    private func read(_ representations: [NSPasteboard.PasteboardType: String]) throws -> String {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        if !representations.isEmpty {
            let item = NSPasteboardItem()
            for (type, value) in representations {
                XCTAssertTrue(item.setString(value, forType: type))
            }
            XCTAssertTrue(board.writeObjects([item]))
        }
        return try ViewerPaste.plainText(from: board)
    }

    @MainActor
    func testPlainTextPreservesUnicodeAndWhitespace() throws {
        let text = "  café\t日本語 🖥️\r\nsecond line\n"
        XCTAssertEqual(try read([.string: text, .html: "<b>formatted</b>"]), text)
    }

    @MainActor
    func testMissingEmptyOrFileContentIsRejected() {
        let cases: [[NSPasteboard.PasteboardType: String]] = [
            [:], [.string: ""], [.html: "<b>formatted</b>"],
            [.fileURL: "file:///fictional/example.txt", .string: "example.txt"]
        ]
        for representations in cases {
            XCTAssertThrowsError(try read(representations)) {
                XCTAssertEqual($0 as? ViewerPaste.Failure, .noText)
            }
        }
    }

    @MainActor
    func testPlainTextLimitCountsUTF8Bytes() throws {
        let atLimit = String(repeating: "📎", count: 16 * 1024)
        XCTAssertEqual(try read([.string: atLimit]), atLimit)
        XCTAssertThrowsError(try read([.string: atLimit + "x"])) {
            XCTAssertEqual($0 as? ViewerPaste.Failure, .tooLarge)
        }
    }

    @MainActor
    func testEmbeddedNullIsRejected() {
        XCTAssertThrowsError(try read([.string: "before\0after"])) {
            XCTAssertEqual($0 as? ViewerPaste.Failure, .unsupported)
        }
    }
}
