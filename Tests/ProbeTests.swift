import AppKit
import XCTest
import WebKit

final class ProbeTests: XCTestCase {
    func testTopLevelPolicy() {
        XCTAssertTrue(Access.permits(Access.home, sample: false))
        XCTAssertTrue(Access.permits(URL(string: "https://account.ui.com/login"), sample: false))
        for value in ["https://unifi.ui.com.example.net/", "https://somebody@unifi.ui.com/",
                      "https://unifi.ui.com:8000/", "http://unifi.ui.com/", "file:///tmp", "data:text/plain,a"] {
            XCTAssertFalse(Access.permits(URL(string: value), sample: false))
        }
        XCTAssertFalse(Access.permits(Access.home, sample: true))
    }

    #if DEBUG
    @MainActor
    private func sample() async throws -> Browser {
        let browser = Browser(sample: true)
        browser.start()
        for _ in 0..<200 {
            if !browser.cards.isEmpty || (!browser.loading && !browser.note.isEmpty) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(browser.cards.map(\.name), ["Aurora", "Ember", "Quartz"], browser.note)
        return browser
    }

    @MainActor
    func testScanHighlightAndNoConnection() async throws {
        let browser = try await sample()
        let card = try XCTUnwrap(browser.cards.first)
        XCTAssertEqual(card.site, "Demo Studio")
        XCTAssertFalse(card.hasAnchor)
        await browser.find(card)
        let animationCount = try await browser.web.evaluateJavaScript("document.getAnimations().length")
        XCTAssertEqual(animationCount as? Int, 1)
        XCTAssertFalse(browser.openedChild)
        let denied = try await Directory.scan(browser.web, sample: false)
        XCTAssertNil(denied)
    }

    @MainActor
    func testDuplicatesAndStaleSelection() async throws {
        let browser = try await sample()
        let first = try XCTUnwrap(browser.cards.first)
        _ = try await browser.web.evaluateJavaScript("""
            const section = document.querySelector('section');
            section.append(section.firstElementChild.cloneNode(true)); void 0
            """)
        await browser.find()
        XCTAssertEqual(browser.cards.map(\.name), ["Ember", "Quartz"])
        await browser.find(first)
        XCTAssertEqual(browser.cards.map(\.name), ["Ember", "Quartz"])
        XCTAssertTrue(browser.note.hasPrefix("The card changed"))
        XCTAssertFalse(browser.openedChild)
    }

    @MainActor
    func testLinkAndDifferentSites() async throws {
        let browser = try await sample()
        _ = try await browser.web.evaluateJavaScript("""
          const copy = document.querySelector("button").cloneNode(true);
          copy.querySelector("small").textContent = "Another site";
          copy.querySelector("b").innerHTML = '<a href="about:blank">Aurora</a>';
          document.querySelector("section").append(copy); void 0
          """)
        await browser.find()
        XCTAssertEqual(browser.cards.count, 4)
        XCTAssertEqual(browser.cards.last?.hasAnchor, true)
        XCTAssertEqual(browser.cards.last?.site, "Another site")
    }

    @MainActor
    func testMissingLabelAndPasswordForm() async throws {
        let browser = try await sample()
        _ = try await browser.web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<input type=password>')")
        await browser.find()
        XCTAssertTrue(browser.cards.isEmpty)
        _ = try await browser.web.evaluateJavaScript("document.querySelector('input').remove(); document.querySelector('h1').remove()")
        await browser.find()
        XCTAssertTrue(browser.cards.isEmpty)
    }

    @MainActor
    func testWebKitPopupWithOpener() async throws {
        let browser = try await sample()
        var child: Browser?
        browser.present = { child = $0 }
        _ = try await browser.web.evaluateJavaScript("document.querySelector('button').click()")
        let popup = try XCTUnwrap(child)
        XCTAssertTrue(browser.openedChild)
        let result = try await popup.web.evaluateJavaScript("window.opener !== null && document.title === 'Aurora'")
        XCTAssertEqual(result as? Bool, true)
        XCTAssertTrue(popup.web.configuration.websiteDataStore === browser.web.configuration.websiteDataStore)
    }
    #endif

    @MainActor
    func testPrivateStores() {
        let live = Browser(sample: false).web.configuration.websiteDataStore
        let another = Browser(sample: false).web.configuration.websiteDataStore
        XCTAssertFalse(live.isPersistent)
        XCTAssertTrue(live === another)
        #if DEBUG
        XCTAssertFalse(live === Browser(sample: true).web.configuration.websiteDataStore)
        #endif
    }

    #if DEBUG
    @MainActor
    func testRenderedCards() async throws {
        let browser = try await sample()
        let image = try await browser.web.takeSnapshot(configuration: nil)
        let shot = XCTAttachment(image: image)
        shot.name = "Offline WebKit sample"
        shot.lifetime = .keepAlways
        add(shot)
        let bytes = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: bytes))
        // Inspect the center of each colored preview, independently of screen scale.
        let positions = try await browser.web.evaluateJavaScript("""
            Array.from(document.querySelectorAll('section button'), button => {
                const r = button.getBoundingClientRect();
                return [(r.x + r.width / 2) / innerWidth, (r.y + r.width * 5 / 16) / innerHeight];
            })
            """)
        let points = try XCTUnwrap(positions as? [[Double]])
        XCTAssertEqual(points.count, 3)
        for (i, point) in points.enumerated() {
            let x = Int(point[0] * Double(bitmap.pixelsWide))
            let y = Int(point[1] * Double(bitmap.pixelsHigh))
            let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            let difference = pixel.blueComponent - pixel.redComponent
            if i == 1 { XCTAssertLessThan(difference, -0.12) }
            else { XCTAssertGreaterThan(difference, 0.12) }
        }
    }
    #endif
}

extension ProbeTests {
    @MainActor
    private func settle(_ browser: Browser, until predicate: () -> Bool,
                        file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<150 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(35))
        }
        XCTFail("Timed out. Last status: \(browser.note)", file: file, line: line)
    }

    @MainActor
    func testReturningToVisibleDirectoryRescansWithoutReloading() async throws {
        let browser = Browser(sample: false)
        browser.web.loadHTMLString("""
            <!doctype html>
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
            <label>Remote Desktops<input type=checkbox checked></label>
            <div style="width:210px;height:160px;cursor:pointer;display:none">
              <span style="display:block">Office</span><span style="display:block">Home</span>
            </div>
            """, baseURL: Access.clients)
        try await settle(browser) { browser.note.hasPrefix("Waiting for desktop cards") }
        // Style-only layout changes don't reach the directory's mutation observer.
        _ = try await browser.web.evaluateJavaScript("""
            document.querySelector('div').style.display = 'block';
            document.dispatchEvent(new Event('visibilitychange', { bubbles: true }));
            """)
        try await settle(browser) { browser.cards.map(\.name) == ["Office"] }
        XCTAssertEqual(browser.web.url, Access.clients)
    }

    @MainActor
    func testLiveCodePathOnLocalHTML() async throws {
        // Give a local HTML string the Site Manager base URL for origin checks.
        // The page has no remote resources. Navigation and card clicks are counted locally.
        let browser = Browser(sample: false)
        let fixture = """
        <!doctype html>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
        <style>.card{width:210px;height:160px;cursor:pointer} .card span{display:block}</style>
        <nav></nav><main><video muted></video></main>
        <script>
        window.visits=0; window.filters=0; window.connections=0;
        const main = document.querySelector('main');
        const add = name => {
          const card=document.createElement('div'); card.className='card';
          card.onclick=()=>connections++;
          card.innerHTML='<span>'+name+'</span><span>Home</span>';
          main.append(card);
        };
        window.ready = () => {
          const link = document.createElement('a'); link.href='/clients';
          link.textContent='NEW'; link.onclick = event => {
            event.preventDefault(); visits++;
            main.innerHTML='<label><span>Remote Desktops</span><input type="checkbox"></label>';
            const control=main.querySelector('input');
            control.onchange=()=>{
              filters++;
              if(control.checked) setTimeout(()=>add('Office'), 150);
              else main.querySelectorAll('.card').forEach(el=>el.remove());
            };
          };
          document.querySelector('nav').append(link);
        };
        </script>
        """
        browser.web.loadHTMLString(fixture, baseURL: Access.home)
        try await settle(browser) { browser.note.hasPrefix("Looking for") }
        _ = try await browser.web.evaluateJavaScript("ready()")
        try await settle(browser) { browser.cards.map(\.name) == ["Office"] }
        _ = try await browser.web.evaluateJavaScript("add('Den')")
        try await settle(browser) { browser.cards.map(\.name) == ["Office","Den"] }
        _ = try await browser.web.evaluateJavaScript("document.querySelector('.card').remove()")
        try await settle(browser) { browser.cards.map(\.name) == ["Den"] }
        _ = try await browser.web.evaluateJavaScript("document.querySelector('input').click()")
        try await settle(browser) { browser.cards.isEmpty && browser.note.hasPrefix("Remote Desktops is off") }
        let counts = try await browser.web.evaluateJavaScript("[visits,filters,connections]")
        XCTAssertEqual(counts as? [Int], [1,2,0])
    }

    #if DEBUG
    @MainActor
    func testAmbiguousNavigationAndLoginAreLeftAlone() async throws {
        let browser = Browser(sample: true)
        browser.web.loadHTMLString("""
        <!doctype html><nav><button>Clients</button><button>Clients</button></nav>
        <table><tr><td><button>Clients</button></td></tr></table>
        <script>window.taps = 0; for(const e of document.querySelectorAll('button')) e.onclick=()=>window.taps++;</script>
        """, baseURL: nil)
        try await settle(browser) { browser.note.hasPrefix("Looking for") }
        _ = try await browser.web.evaluateJavaScript("""
          document.querySelector('nav button').remove();
          document.body.insertAdjacentHTML('beforeend','<input type=password>');
          """)
        try await settle(browser) { browser.note.hasPrefix("Use your password") }
        let untouched = try await browser.web.evaluateJavaScript("window.taps")
        XCTAssertEqual(untouched as? Int, 0)
        _ = try await browser.web.evaluateJavaScript("document.querySelector('input').remove()")
        try await settle(browser) { browser.note.hasPrefix("Opening Clients") || browser.note.hasPrefix("Looking for") }
        let counts = try await browser.web.evaluateJavaScript("window.taps")
        XCTAssertEqual(counts as? Int, 1)
    }
    #endif

    @MainActor
    func testOptInStoreDoesNotReplacePrivateOrSample() {
        let persistent = Browser(sample: false, remember: true).web.configuration.websiteDataStore
        XCTAssertTrue(persistent.isPersistent)
        XCTAssertFalse(Browser(sample: false).web.configuration.websiteDataStore.isPersistent)
        #if DEBUG
        XCTAssertFalse(Browser(sample: true, remember: true).web.configuration.websiteDataStore.isPersistent)
        #endif
    }
}

#if DEBUG
extension ProbeTests {
    @MainActor
    func testConnectOpensOneDistinctViewerPerActivation() async throws {
        let browser = try await sample()
        let directory = browser.cards
        var viewers: [Browser] = []
        browser.present = { viewers.append($0) }

        for name in ["Ember", "Aurora"] {
            let item = try XCTUnwrap(directory.first { $0.name == name })
            let before = viewers.count
            await browser.connect(item)
            XCTAssertEqual(viewers.count, before + 1, browser.note)
            let viewer = try XCTUnwrap(viewers.last)
            XCTAssertFalse(viewer.web === browser.web)
            let title = try await viewer.web.evaluateJavaScript("document.title")
            XCTAssertEqual(title as? String, name)
            XCTAssertEqual(browser.cards, directory)
        }
        XCTAssertFalse(viewers.first === viewers.last)
    }

    @MainActor
    private func assertConnectionRejected(after change: String, file: StaticString = #filePath,
                                          line: UInt = #line) async throws {
        let browser = try await sample()
        let item = try XCTUnwrap(browser.cards.first)
        var viewers: [Browser] = []
        browser.present = { viewers.append($0) }

        // Change the page after the sidebar snapshot, then use the old selection immediately.
        _ = try await browser.web.evaluateJavaScript("""
            window.activations = 0;
            document.addEventListener('click', () => window.activations++, true);
            const card = document.querySelector('section button');
            \(change)
            void 0;
            """)
        await browser.connect(item)
        let clicks = try await browser.web.evaluateJavaScript("window.activations")
        XCTAssertEqual(clicks as? Int, 0, change, file: file, line: line)
        XCTAssertTrue(viewers.isEmpty, change, file: file, line: line)
        XCTAssertFalse(browser.openedChild, change, file: file, line: line)
    }

    @MainActor
    func testConnectRejectsDuplicateAtSameSite() async throws {
        try await assertConnectionRejected(after: "card.after(card.cloneNode(true));")
    }

    @MainActor
    func testConnectRejectsDisabledCards() async throws {
        try await assertConnectionRejected(after: "card.disabled = true;")
        try await assertConnectionRejected(after: "card.setAttribute('aria-disabled', 'true');")
    }

    @MainActor
    func testConnectRejectsSignedOutPageWithOldCards() async throws {
        try await assertConnectionRejected(after: "document.body.insertAdjacentHTML('beforeend', '<input type=password>');")
    }

    @MainActor
    func testConnectRejectsStaleNameOrSite() async throws {
        try await assertConnectionRejected(after: "card.querySelector('b').textContent = 'Another Mac';")
        try await assertConnectionRejected(after: "card.querySelector('small').textContent = 'Another site';")
        try await assertConnectionRejected(after: "card.remove();")
    }
}

extension ProbeTests {
    @MainActor
    func testInlineViewerMovesOriginalWebViewAndRefreshesDirectory() async throws {
        let original = try await sample()
        var next: Browser?
        var viewer: Browser?
        original.replaceDirectory = { next = $0 }
        original.present = { viewer = $0 }
        let watching = try await original.web.evaluateJavaScript(
            "typeof window.__deskSkiffStop === 'function'", contentWorld: .defaultClient)
        XCTAssertEqual(watching as? Bool, true)
        let ember = try XCTUnwrap(original.cards.first { $0.name == "Ember" })
        let web = original.web
        _ = try await web.evaluateJavaScript("""
        document.querySelector('section').children[1].onclick = () => {
            document.body.replaceChildren(document.createTextNode('Inline desktop'));
            document.body.setAttribute('data-sample-viewer', '');
        }; void 0
        """)
        await original.connect(ember)
        let session = try XCTUnwrap(viewer)
        XCTAssertTrue(session.web === web)
        XCTAssertEqual(session.session, ember)
        let stopped = try await session.web.evaluateJavaScript(
            "typeof window.__deskSkiffStop === 'undefined'", contentWorld: .defaultClient)
        XCTAssertEqual(stopped as? Bool, true)
        let title = try await session.web.evaluateJavaScript("document.body.textContent")
        XCTAssertEqual(title as? String, "Inline desktop")
        let replacement = try XCTUnwrap(next)
        XCTAssertFalse(replacement === original)
        try await settle(replacement) { replacement.cards.contains(ember) }
        XCTAssertNil(replacement.session)
    }

    @MainActor
    func testInertClickKeepsTheDirectory() async throws {
        let browser = try await sample()
        let selected = try XCTUnwrap(browser.cards.first)
        browser.replaceDirectory = { _ in XCTFail("No viewer appeared") }
        browser.present = { _ in XCTFail("No session should be created") }
        _ = try await browser.web.evaluateJavaScript("document.querySelector('button').onclick = null")
        await browser.connect(selected)
        XCTAssertNil(browser.session)
        XCTAssertNotNil(browser.connectionIssue)
        XCTAssertTrue(browser.cards.contains(selected))
        XCTAssertFalse(browser.connecting)
    }

    @MainActor
    func testDelayedPopupKeepsTheSelectedMachine() async throws {
        let browser = try await sample()
        let selected = try XCTUnwrap(browser.cards.first)
        var children: [Browser] = []
        browser.replaceDirectory = { _ in XCTFail("The directory must stay in place") }
        browser.present = { children.append($0) }
        _ = try await browser.web.evaluateJavaScript("""
            const button = document.querySelector('button')
            const later = button.onclick
            button.onclick = () => setTimeout(later, 600)
            void 0
            """)
        await browser.connect(selected)
        XCTAssertEqual(children.count, 1)
        XCTAssertEqual(children.first?.session, selected)
        XCTAssertNil(browser.session)
        XCTAssertNil(browser.connectionIssue)
        XCTAssertTrue(browser.cards.contains(selected))
    }

    @MainActor
    func testPopupLeavesOriginalWebViewInPlace() async throws {
        let original = try await sample()
        var child: Browser?
        original.present = { child = $0 }
        original.replaceDirectory = { _ in XCTFail("A popup must leave the original window intact") }
        let selected = try XCTUnwrap(original.cards.last)
        await original.connect(selected)
        XCTAssertEqual(child?.session, selected)
        XCTAssertNil(original.session)
        XCTAssertEqual(original.cards.count, 3)
    }
}
#endif

@MainActor
private final class RequestRecorder: NSObject, WKNavigationDelegate {
    var requests: [URL] = []

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let url = action.request.url { requests.append(url) }
        return .cancel
    }
}

extension ProbeTests {
    @MainActor
    func testWelcomeAndOptOutDoNotOpenAnyWebProfile() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var firstWindow = DirectoryLaunch.pending
        XCTAssertNil(firstWindow.begin(request: nil, defaults: defaults))
        XCTAssertEqual(firstWindow, .welcome)
        defaults.set(true, forKey: "rememberSiteManager")
        XCTAssertNil(firstWindow.begin(request: nil, defaults: defaults), "Toggling must not auto-connect this window")
        var explicit = DirectoryLaunch.pending
        XCTAssertNil(explicit.begin(request: .welcome, defaults: defaults))
        defaults.set(false, forKey: "rememberSiteManager")
        var nextWindow = DirectoryLaunch.pending
        XCTAssertNil(nextWindow.begin(request: nil, defaults: defaults))
    }

    @MainActor
    func testRememberedLaunchRequestsOnlyClients() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Use the preference key from earlier builds to catch accidental migrations.
        defaults.set(true, forKey: "rememberSiteManager")
        var launch = DirectoryLaunch.pending
        let directory = try XCTUnwrap(launch.begin(request: nil, defaults: defaults))
        XCTAssertEqual(launch, .restoring)
        XCTAssertNil(launch.begin(request: nil, defaults: defaults))
        XCTAssertFalse(directory.hasStartupResult)
        XCTAssertTrue(directory.web.configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(directory.library === MachineLibrary.remembered)
        XCTAssertTrue(directory.cards.isEmpty)
        XCTAssertNil(directory.session)
        let recorder = RequestRecorder()
        directory.web.navigationDelegate = recorder
        directory.start()
        try await settle(directory) { !recorder.requests.isEmpty }
        XCTAssertEqual(recorder.requests, [Access.clients])
        XCTAssertFalse(directory.openedChild)
    }

    func testUnknownRestoredWindowDoesNotConnect() throws {
        let decoder = JSONDecoder()
        let request = try decoder.decode(WindowRequest.self, from: Data(#""retired""#.utf8))
        XCTAssertEqual(request, .welcome)
        #if !DEBUG
        let sample = try decoder.decode(WindowRequest.self, from: Data(#""sample""#.utf8))
        XCTAssertEqual(sample, .welcome)
        #endif
    }

    #if DEBUG
    @MainActor
    func testExplicitSampleIgnoresRememberedProfile() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "rememberSiteManager")
        var launch = DirectoryLaunch.pending
        let directory = try XCTUnwrap(launch.begin(request: .sample, defaults: defaults))
        XCTAssertEqual(launch, .active)
        XCTAssertFalse(directory.web.configuration.websiteDataStore.isPersistent)
        XCTAssertTrue(directory.library === MachineLibrary.sample)
        directory.start()
        try await settle(directory) { directory.cards.count == 3 }
        XCTAssertEqual(directory.web.url?.absoluteString, "about:blank")
        XCTAssertEqual(directory.cards.map(\.name), ["Aurora", "Ember", "Quartz"])
        XCTAssertTrue(defaults.bool(forKey: "rememberSiteManager"))
    }
    #endif

    @MainActor
    func testInterruptedStartupRevealsRecoveryAndClearsFailureOnRetry() throws {
        let directory = Browser(sample: false, remember: true)
        directory.webView(directory.web, didFailProvisionalNavigation: nil, withError: URLError(.cancelled))
        XCTAssertFalse(directory.hasStartupResult)
        directory.webView(directory.web, didFailProvisionalNavigation: nil, withError: URLError(.notConnectedToInternet))
        XCTAssertTrue(directory.hasStartupResult)
        XCTAssertTrue(directory.cards.isEmpty)
        directory.webView(directory.web, didStartProvisionalNavigation: nil)
        XCTAssertFalse(directory.hasStartupResult)
    }

    @MainActor
    func testRememberedLaunchShowsExpiredSignInThenDiscoversCards() async throws {
        let directory = Browser(sample: false, remember: true)
        directory.web.loadHTMLString("""
        <!doctype html>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>.card{width:210px;height:160px;cursor:pointer} .card span{display:block}</style>
        <input type="password"><span>Remote Desktops</span>
        <div class="card"><span>Aurora</span><span>Demo Studio</span></div>
        """, baseURL: Access.clients)
        try await settle(directory) { directory.requiresSignIn }
        XCTAssertTrue(directory.hasStartupResult)
        XCTAssertTrue(directory.cards.isEmpty)
        _ = try await directory.web.evaluateJavaScript("document.querySelector('input').remove()")
        try await settle(directory) { directory.cards.map(\.name) == ["Aurora"] }
        XCTAssertFalse(directory.requiresSignIn)
        XCTAssertTrue(directory.hasStartupResult)
        XCTAssertFalse(directory.openedChild)
    }

    @MainActor
    private func pairedDirectory() async throws -> Browser {
        let directory = Browser(sample: false)
        // In-memory markup with only fictional viewer destinations. Nothing loads over the network.
        let html = """
        <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
        <style>section{display:flex} .card{width:230px;height:180px} button{width:220px;height:160px}
        b,small{display:block}</style>
        <div role="dialog" hidden></div>
        <span>Remote Desktops</span><section></section>
        <script>
        window.clicked = 0;
        document.addEventListener('click',e=>{e.preventDefault(); clicked++},true);
        for (const [name, id] of [['Office',1],['Den',2],['Studio',3]]) {
          const card = document.createElement('div');
          card.className = 'card';
          card.innerHTML = '<a aria-label="Open remote session on '+name+'" href="/clients/remote/console%3A1/site/unit%3A'+id+'"></a>' +
                           '<button><b>'+name+'</b><small>Home</small></button>';
          document.querySelector('section').append(card);
        }
        </script>
        """
        directory.web.loadHTMLString(html, baseURL: Access.clients)
        try await settle(directory) { directory.cards.map(\.name) == ["Office","Den","Studio"] }
        return directory
    }

    @MainActor
    func testSeparateViewerLoadsOnlyTheSelectedCardLink() async throws {
        let directory = try await pairedDirectory()
        let original = directory.web
        let recorder = RequestRecorder()
        var viewers: [Browser] = []
        directory.present = { viewer in
            viewer.web.navigationDelegate = recorder
            viewers.append(viewer)
        }
        directory.replaceDirectory = { _ in XCTFail("The directory must stay in place") }
        let item = try XCTUnwrap(directory.cards.first { $0.name == "Den" })
        XCTAssertTrue(item.hasAnchor)
        await directory.connect(item)
        try await settle(directory) { recorder.requests.count == 1 || viewers.isEmpty }
        let viewer = try XCTUnwrap(viewers.first)
        XCTAssertEqual(viewers.count, 1)
        XCTAssertEqual(recorder.requests.map(\.absoluteString), ["https://unifi.ui.com/clients/remote/console%3A1/site/unit%3A2"])
        XCTAssertEqual(viewer.session, item)
        XCTAssertFalse(viewer.web === original)
        XCTAssertTrue(directory.web === original)
        XCTAssertTrue(viewer.web.configuration.websiteDataStore === original.configuration.websiteDataStore)
        XCTAssertEqual(directory.cards.count, 3)
        let clicked = try await original.evaluateJavaScript("clicked")
        XCTAssertEqual(clicked as? Int, 0)
    }

    @MainActor
    func testRejectsAmbiguousOrChangedViewerLinks() async throws {
        let directory = try await pairedDirectory()
        let first = try XCTUnwrap(directory.cards.first)
        for change in [
            "link.href = 'https://example.org/clients/remote/console/site/unit'",
            "link.href = '/clients/remote/console%3A1/site/unit%3A2'",
            "link.href = '/clients/remote/console%3A1/site/unit%3A99'",
            "link.href = '/settings'",
            "link.remove()",
            "link.setAttribute('aria-label','Open remote session on Other')",
            "link.after(link.cloneNode())",
            "card.querySelector('button').disabled = true",
            "document.querySelector('[role=dialog]').hidden = false"
        ] {
            _ = try await directory.web.evaluateJavaScript("""
                (()=>{ const card = document.querySelector('.card');
                  window.restore = card.cloneNode(true); const link=card.querySelector('a');
                  \(change);
                })()
                """)
            let result = try await Directory.activate(first, in: directory.web, sample: false)
            XCTAssertEqual(result, .unavailable, change)
            _ = try await directory.web.evaluateJavaScript("document.querySelector('.card').replaceWith(window.restore)")
        }
        let clicked = try await directory.web.evaluateJavaScript("clicked")
        XCTAssertEqual(clicked as? Int, 0)
    }

    @MainActor
    func testChangedSessionLinkRequiresANewSelection() async throws {
        let browser = try await pairedDirectory()
        let old = try XCTUnwrap(browser.cards.first)
        let refreshed = try await Directory.scan(browser.web, sample: false)
        XCTAssertEqual(old, refreshed?.first)
        _ = try await browser.web.evaluateJavaScript("""
            document.querySelector('a').href = '/clients/remote/other/site/unit'; void 0
            """)
        try await settle(browser) { browser.cards.first?.linkID != old.linkID }
        let updated = try XCTUnwrap(browser.cards.first)
        XCTAssertEqual(updated.id, old.id)
        XCTAssertNotEqual(updated, old)
        let stale = try await Directory.activate(old, in: browser.web, sample: false)
        XCTAssertEqual(stale, .unavailable)
        let current = try await Directory.activate(updated, in: browser.web, sample: false)
        XCTAssertEqual(current, .viewer(try XCTUnwrap(URL(string: "https://unifi.ui.com/clients/remote/other/site/unit"))))
    }

    func testViewerDestinationIsRestrictedToSiteManager() {
        XCTAssertEqual(Access.clients.absoluteString, "https://unifi.ui.com/clients")
        let valid = "https://unifi.ui.com/clients/remote/one/two/three"
        XCTAssertNotNil(Access.viewerURL(valid))
        for link in [valid + "/four", valid + "?next=other", valid + "#fragment", valid + "%2Fother",
                     "https://unifi.ui.com/clients/remote/one/two/", "https://unifi.ui.com/clients/remote/../two/three",
                     "https://unifi.ui.com/clients/remote/one%2Ftwo/three", "https://account.ui.com/clients/remote/a/b/c",
                     "https://user@unifi.ui.com/clients/remote/a/b/c", "https://unifi.ui.com:1234/clients/remote/a/b/c",
                     "http://unifi.ui.com/clients/remote/a/b/c", "about:blank"] {
            XCTAssertNil(Access.viewerURL(link), link)
        }
    }
}
