import AppKit
import WebKit
import XCTest

final class ViewerPasteTests: XCTestCase {
    private let address = URL(string: "https://unifi.ui.com/clients/remote/example/site/demo")!

    @MainActor
    private func fixture(at url: URL? = nil) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 520), configuration: config)
        web.loadHTMLString("""
            <!doctype html>
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
            <video width=600 height=300></video>
            <button aria-label="Clipboard" aria-pressed="false" id="toggle">Clipboard</button>
            <section hidden><textarea placeholder="Paste text"></textarea><button id="send" disabled>Paste</button></section>
            <script>
            window.events = []; window.openCount=0;
            const section=document.querySelector('section'), field=document.querySelector('textarea');
            const toggle=document.querySelector('#toggle'), send=document.querySelector('#send');
            toggle.onclick = () => {
                openCount++;
                toggle.setAttribute('aria-pressed','true');
                setTimeout(()=>{section.hidden=false;field.focus()},70);
            };
            field.oninput = () => {send.disabled=!field.value};
            send.onclick = () => {events.push(field.value);field.value='';section.hidden=true};
            </script>
            """, baseURL: url ?? address)
        for _ in 0..<100 {
            if !web.isLoading && web.url != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        // Local metadata only. No genuine video, screen capture, account or network request.
        _ = try await web.callAsyncJavaScript("""
            const video = document.querySelector('video');
            for (const [key,value] of Object.entries({paused:false,ended:false,readyState:4,currentTime:10,videoWidth:600}))
                Object.defineProperty(video,key,{value,configurable:true});
            return true;
            """, contentWorld: .defaultClient)
        return web
    }

    @MainActor
    private func paste(_ text: String = "Sample", to web: WKWebView, at url: URL? = nil,
                       isCurrent: () -> Bool = { true }) async -> ViewerPaste.Outcome {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString(text, forType: .string))
        return await ViewerPaste.deliver(in: web, address: url ?? address, board: board,
                                         change: board.changeCount, isCurrent: isCurrent)
    }

    @MainActor
    func testViewerGetsOnePlainTextPasteEvenWithDelayedPanel() async throws {
        let web = try await fixture()
        let text = "café «東京» 🖥️\r\n' \" $ <script>1</script>"
        let result = await paste(text, to: web)
        XCTAssertEqual(result, .sent)
        let entries = try await web.evaluateJavaScript("events")
        XCTAssertEqual(entries as? [String], [text.replacingOccurrences(of: "\r\n", with: "\n")])
        let taps = try await web.evaluateJavaScript("openCount")
        XCTAssertEqual(taps as? Int, 1)
    }

    @MainActor
    func testEmberPanelOutsideViewerWithDelayedPasteButton() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("""
        field.placeholder='Input your text here';
        section.insertAdjacentHTML('beforeend','<button>Detach</button><button>English (US) Layout</button><button>Close</button>');
        toggle.onclick=()=>{
           toggle.hidden=true;section.hidden=false;field.focus();
        };
        field.oninput=()=>setTimeout(()=>send.disabled=false,90);
        void 0
        """)
        let status = await paste("DeskSkiff 51", to: web)
        XCTAssertEqual(status, .sent)
        let events = try await web.evaluateJavaScript("events")
        XCTAssertEqual(events as? [String], ["DeskSkiff 51"])
    }

    @MainActor
    func testSubsequentPasteUsesAnAutoDismissedEmptyPanel() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("""
            field.placeholder = 'Input your text here';
            section.insertAdjacentHTML('beforeend','<button id="dismiss">Close</button>');
            document.querySelector('#dismiss').onclick = () => {
                field.blur(); section.hidden=true; toggle.setAttribute('aria-pressed','false');
            };
            send.onclick = () => {
                events.push(field.value);
                setTimeout(() => { field.value=''; send.disabled=true }, 50);
            };
            void 0;
            """)
        for marker in ["First", "Second"] {
            let result = await paste(marker, to: web)
            XCTAssertEqual(result, .sent)
            let closed = try await web.evaluateJavaScript("section.hidden")
            XCTAssertEqual(closed as? Bool, true)
        }
        let entries = try await web.evaluateJavaScript("events")
        XCTAssertEqual(entries as? [String], ["First", "Second"])
        // Simulate an already open panel without focus. It belongs to the user.
        _ = try await web.evaluateJavaScript("section.hidden=false; void 0")
        let result = await paste("Third", to: web)
        XCTAssertEqual(result, .sent)
        let shown = try await web.evaluateJavaScript("!section.hidden")
        XCTAssertEqual(shown as? Bool, true)
    }

    @MainActor
    func testDoNotDismissAChangedDraft() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("""
            field.placeholder = 'Input your text here';
            section.insertAdjacentHTML('beforeend','<button id="dismiss">Close</button>');
            document.querySelector('#dismiss').onclick = () => { section.hidden=true };
            send.onclick = () => { events.push(field.value); field.value='New draft'; send.disabled=true; };
            void 0;
            """)
        let result = await paste("Test", to: web)
        XCTAssertEqual(result, .sent)
        let preserved = try await web.evaluateJavaScript("!section.hidden && field.value === 'New draft' && events.length === 1")
        XCTAssertEqual(preserved as? Bool, true)
    }

    @MainActor
    func testViewerAdoptsOnlyItsOwnStreamRoute() async throws {
        let stream = address.appendingPathComponent("stream")
        XCTAssertNil(Access.viewerURL(stream.absoluteString))
        XCTAssertTrue(Access.matchesViewer(stream, launch: address))
        XCTAssertTrue(Access.matchesViewer(address, launch: address))
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("history.replaceState(null,'',location.pathname + '/stream')")
        for _ in 0..<30 where web.url != stream { try await Task.sleep(for: .milliseconds(20)) }
        let stale = await paste(to: web)
        XCTAssertEqual(stale, .changed)
        let result = await paste("DeskSkiff 62", to: web, at: stream)
        XCTAssertEqual(result, .sent)
        let entries = try await web.evaluateJavaScript("events")
        XCTAssertEqual(entries as? [String], ["DeskSkiff 62"])
        for invalid in ["/stream/foo", "/stream?x=1", "/stream#fragment", "/other", "/stream/",
                        "/STREAM", "/%73tream", "/stream/stream"] {
            XCTAssertFalse(Access.matchesViewer(try XCTUnwrap(URL(string: address.absoluteString + invalid)), launch: address))
        }
        for invalid in ["https://unifi.ui.com/clients/remote/example/site/else/stream",
                        "https://account.ui.com/clients/remote/example/site/demo/stream",
                        "https://unifi.ui.com/clients/remote/example/else/demo/stream",
                        "https://unifi.ui.com/clients/remote/other/site/demo/stream",
                        "https://unifi.ui.com/clients/remote/example/site/dem%2Fo/stream"] {
            XCTAssertFalse(Access.matchesViewer(try XCTUnwrap(URL(string: invalid)), launch: address))
        }
    }

    @MainActor
    func testDirectoryLoginAndWrongMachineCannotReceiveText() async throws {
        let web = try await fixture()
        for target in [Access.clients, URL(string:"https://account.ui.com/")!,
                       URL(string:"https://unifi.ui.com/clients/remote/example/site/another")!] {
            let mismatch = await paste(to: web, at: target)
            XCTAssertEqual(mismatch, .changed)
            let other = try await fixture(at: target)
            let blocked = await paste(to: other, at: target == Access.clients ? target : address)
            XCTAssertEqual(blocked, .changed)
        }
        let opens = try await web.evaluateJavaScript("openCount")
        XCTAssertEqual(opens as? Int, 0)
    }

    @MainActor
    func testInactiveOrStoppedViewerNeverOpensPanel() async throws {
        let web = try await fixture()
        let yes = await ViewerPaste.playing(in: web, address: address)
        XCTAssertTrue(yes)
        let canceled = await paste(to: web, isCurrent: { false })
        XCTAssertEqual(canceled, .changed)
        _ = try await web.evaluateJavaScript("document.querySelector('video').remove()")
        let no = await ViewerPaste.playing(in: web, address: address)
        XCTAssertFalse(no)
        let stopped = await paste(to: web)
        XCTAssertEqual(stopped, .notPlaying)
        let opens = try await web.evaluateJavaScript("openCount")
        XCTAssertEqual(opens as? Int, 0)
    }

    @MainActor
    func testFocusLossDuringPanelOpeningCancelsTransfer() async throws {
        let web = try await fixture()
        var checks = 0
        let result = await paste(to: web) { checks += 1; return checks < 4 }
        XCTAssertEqual(result, .changed)
        let sends = try await web.evaluateJavaScript("[events.length,field.value.length]")
        XCTAssertEqual(sends as? [Int], [0,0])
    }

    @MainActor
    func testNoOverwriteAndPreserveLocalFieldPaste() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("section.hidden=false;field.value='Draft';void 0")
        let occupied = await paste(to: web)
        XCTAssertEqual(occupied, .occupied)
        _ = try await web.evaluateJavaScript("field.focus()")
        let editing = await paste(to: web)
        XCTAssertEqual(editing, .editing)
        let result = try await web.evaluateJavaScript("field.value === 'Draft' && events.length === 0")
        XCTAssertEqual(result as? Bool, true)
    }

    @MainActor
    func testMissingOrAmbiguousControlsDoNotSend() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("toggle.after(toggle.cloneNode(true))")
        let duplicate = await paste(to: web)
        XCTAssertEqual(duplicate, .unsupported)
        _ = try await web.evaluateJavaScript("document.querySelectorAll('#toggle').forEach(n=>n.remove())")
        let missing = await paste(to: web)
        XCTAssertEqual(missing, .unsupported)
        let taps = try await web.evaluateJavaScript("openCount")
        XCTAssertEqual(taps as? Int, 0)
    }

    @MainActor
    func testClipboardChangeBeforeTransferCancelsPaste() async throws {
        let web = try await fixture()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        XCTAssertTrue(board.setString("First", forType: .string))
        let change = board.changeCount
        var checks = 0
        let result = await ViewerPaste.deliver(in: web, address: address, board: board, change: change) {
            checks += 1
            if checks == 4 {
                board.clearContents()
                XCTAssertTrue(board.setString("Second", forType: .string))
            }
            return true
        }
        XCTAssertEqual(result, .changed)
        let untouched = try await web.evaluateJavaScript("events.length === 0 && field.value === ''")
        XCTAssertEqual(untouched as? Bool, true)
    }

    @MainActor
    func testRejectsFeedbackFormAndFieldLengthLimit() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("""
            section.hidden=false;field.placeholder='Feedback';send.textContent='Send';
            toggle.setAttribute('aria-pressed','true');
            """)
        let unrelated = await paste(to: web)
        XCTAssertEqual(unrelated, .unsupported)
        _ = try await web.evaluateJavaScript("""
            field.placeholder='Paste text';field.maxLength=3;send.textContent='Paste';void 0
            """)
        let tooLong = await paste(to: web)
        XCTAssertEqual(tooLong, .tooLarge)
        let untouched = try await web.evaluateJavaScript("events.length === 0 && field.value === ''")
        XCTAssertEqual(untouched as? Bool, true)
    }

    @MainActor
    func testDisabledSendRequiresReviewWithoutRepeating() async throws {
        let web = try await fixture()
        _ = try await web.evaluateJavaScript("field.oninput=null")
        let result = await paste(to: web)
        XCTAssertEqual(result, .review)
        let handled = try await web.evaluateJavaScript("openCount === 1 && field.value === 'Sample' && !events.length")
        XCTAssertEqual(handled as? Bool, true)
    }
}
