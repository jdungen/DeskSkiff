import Foundation
import WebKit
import XCTest

final class GalleryTests: XCTestCase {
    private func machine(_ name: String, site: String = "Home", link: String = "initial") -> Desktop {
        Desktop(name: name, site: site, hasAnchor: true, linkID: link)
    }

    @MainActor
    func testFavoritesUseNameAndSiteAcrossDirectoryRefreshes() {
        let library = MachineLibrary()
        let home = machine("Studio")
        let cabin = machine("Studio", site: "Cabin")
        let updated = machine("Studio", link: "replacement")
        let cards = [cabin, updated]
        library.toggleFavorite(home)
        XCTAssertEqual(library.filtered(cards, by: .favorites), [updated])
        library.toggleFavorite(cabin)
        library.toggleFavorite(updated)
        XCTAssertEqual(library.filtered(cards, by: .favorites), [cabin])
    }

    @MainActor
    func testSavedLibraryRoundTripAndPrivateIsolation() throws {
        let suite = "DeskSkiff.GalleryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let saved = MachineLibrary(defaults: defaults)
        let home = machine("Office")
        let cabin = machine("Office", site: "Cabin")
        saved.toggleFavorite(home)
        saved.record(home)
        saved.record(cabin)

        let ephemeral = MachineLibrary()
        XCTAssertTrue(ephemeral.favorites.isEmpty)
        XCTAssertTrue(ephemeral.recent.isEmpty)
        ephemeral.toggleFavorite(cabin)
        ephemeral.record(home)
        ephemeral.clearRecent()

        let reloaded = MachineLibrary(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reloaded.favorites, [home.id])
        XCTAssertEqual(reloaded.recent, [cabin.id, home.id])
        reloaded.clearRecent()
        let cleared = MachineLibrary(defaults: defaults)
        XCTAssertTrue(cleared.recent.isEmpty)
        XCTAssertEqual(cleared.favorites, [home.id])
        XCTAssertEqual(ephemeral.favorites, [cabin.id])
    }

    @MainActor
    func testSearchMatchesNameOrSiteWithinCollection() {
        let library = MachineLibrary()
        let office = machine("Office")
        let studio = machine("Studio")
        let cabin = machine("Office", site: "Cabin")
        let cards = [office, studio, cabin]
        library.toggleFavorite(cabin)
        library.record(office)
        library.record(studio)
        XCTAssertEqual(library.filtered(cards, by: .all, query: "  fFiC\n"), [office, cabin])
        XCTAssertEqual(library.filtered(cards, by: .site("Home"), query: "Off"), [office])
        XCTAssertEqual(library.filtered(cards, by: .favorites, query: "office"), [cabin])
        XCTAssertEqual(library.filtered(cards, by: .recent, query: "hOME"), [studio, office])
        XCTAssertEqual(library.filtered(cards, by: .all, query: " \n"), cards)
        XCTAssertTrue(library.filtered(cards, by: .sessions).isEmpty)
    }

    @MainActor
    func testRecentIsNewestFirstUniqueAndLimitedToTwentyMachines() {
        let library = MachineLibrary()
        let cards = (0..<22).map { machine("Computer \($0)") }
        for card in cards { library.record(card) }
        XCTAssertEqual(library.recent, cards.suffix(20).reversed().map(\.id))
        library.record(machine("Computer 4", link: "refreshed"))
        let expected = [cards[4]] + cards.suffix(20).reversed().filter { $0.id != cards[4].id }
        XCTAssertEqual(library.filtered(cards, by: .recent), expected)
        XCTAssertEqual(library.recent.count, 20)
        library.clearRecent()
        XCTAssertTrue(library.filtered(cards, by: .recent).isEmpty)
    }

    @MainActor
    func testStaleBookmarksDoNotCreateMachines() {
        let library = MachineLibrary()
        let missing = machine("Office")
        let present = machine("Office", site: "Cabin")
        library.toggleFavorite(missing)
        library.record(present)
        library.record(missing)
        let current = library.machines([present])
        XCTAssertEqual(current, [present])
        XCTAssertTrue(library.filtered(current, by: .favorites).isEmpty)
        XCTAssertEqual(library.filtered(current, by: .recent), [present])
        XCTAssertTrue(library.machines([]).isEmpty)
    }

    @MainActor
    func testOpenWindowSurvivesCardRefreshAndIsRemovedAfterClose() {
        let library = MachineLibrary()
        let item = machine("Office")
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
        library.register(window, for: item)
        XCTAssertTrue(library.hasWindow(item))
        XCTAssertEqual(library.filtered(library.machines([]), by: .sessions), [item])
        let changed = machine("Office", link: "new")
        XCTAssertEqual(library.machines([changed]), [changed])
        XCTAssertTrue(library.hasWindow(changed))
        library.unregister(window)
        XCTAssertFalse(library.hasWindow(changed))
        XCTAssertEqual(library.machines([]), [])
    }

    @MainActor
    func testBusyTwoButtonCardIsListedAndCannotBeActivated() async throws {
        let browser = Browser(sample: false)
        // Supply the origin for the directory guard. All content is inline.
        browser.web.loadHTMLString("""
            <!doctype html>
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
            <style>
              article { width:240px; height:180px }
              button,b,small { display:block }
              button { width:220px; height:80px }
            </style>
            <span>Remote Desktops</span>
            <article>
              <button>Open Ember</button>
              <button><b>Ember</b><small>Home</small></button>
            </article>
            <script>
              window.clicks = 0;
              document.addEventListener('click', () => window.clicks++, true);
            </script>
            """, baseURL: Access.clients)
        for _ in 0..<200 {
            if !browser.cards.isEmpty { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(browser.cards.count, 1, browser.note)
        let card = try XCTUnwrap(browser.cards.first)
        XCTAssertEqual(card.name, "Ember")
        XCTAssertEqual(card.site, "Home")
        XCTAssertTrue(card.inUse)
        XCTAssertFalse(card.hasAnchor)
        XCTAssertNil(card.linkID)
        let activation = try await Directory.activate(card, in: browser.web, sample: false)
        XCTAssertEqual(activation, .unavailable)
        let clicks = try await browser.web.evaluateJavaScript("window.clicks")
        XCTAssertEqual(clicks as? Int, 0)
    }
}
