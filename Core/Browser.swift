import SwiftUI
import AppKit
import Observation
import WebKit

@MainActor
private final class DirectoryBridge: NSObject, WKScriptMessageHandler {
    weak var owner: Browser?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let owner, message.webView === owner.web, message.frameInfo.isMainFrame,
              message.name == Directory.channel,
              let body = message.body as? [String: Any], let ticket = body["ticket"] as? Int,
              let raw = body["result"] as? String, raw.utf8.count < 2_000_000,
              let result = try? JSONDecoder().decode(Listing.self, from: Data(raw.utf8)) else { return }
        let origin = message.frameInfo.securityOrigin
        if owner.sample {
            guard owner.web.url?.absoluteString == "about:blank" else { return }
        } else {
            guard origin.protocol == "https", origin.host == Access.home.host(),
                  [0, 443].contains(origin.port), owner.web.url?.host() == origin.host else { return }
        }
        owner.show(result, ticket: ticket)
    }
}

@MainActor @Observable
final class Browser: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    // Keep the private live profile separate from both the sample and the opt-in persistent store.
    private static let liveStore = WKWebsiteDataStore.nonPersistent()
    private static var children: [ObjectIdentifier: Browser] = [:]
    #if DEBUG
    let sample: Bool
    var sampleTitle: String? { sample ? "Offline Sample" : nil }
    #else
    var sample: Bool { false }
    var sampleTitle: String? { nil }
    #endif
    let library: MachineLibrary
    let web: WKWebView
    private let isChild: Bool
    var cards: [Desktop] = []
    var note = ""
    var origin = ""
    var loading = false
    private(set) var requiresSignIn = false
    private(set) var directoryFailed = false
    var hasStartupResult: Bool {
        requiresSignIn || directoryFailed || (!loading && origin == Access.home.host() && !cards.isEmpty)
    }
    var openedChild = false
    private(set) var session: Desktop?
    private(set) var connecting = false
    private(set) var connectionIssue: String?
    private(set) var videoPlaying = false
    private(set) var audio: ViewerAudio = .unknown
    @ObservationIgnored private var audioRevision = 0
    private(set) var waitingReason = "Waiting for video"
    private(set) var pasteBusy = false
    private(set) var pasteNotice = ""
    private var viewerLaunch: URL?
    private var viewerAddress: URL?
    @ObservationIgnored private var pasteTask: Task<Void, Never>?
    @ObservationIgnored private var clearNotice: Task<Void, Never>?
    @ObservationIgnored private var pending: Desktop?
    @ObservationIgnored private var videoCheck: Task<Void, Never>?
    @ObservationIgnored private var viewerPlayback = ViewerPlayback()
    @ObservationIgnored private let remember: Bool
    @ObservationIgnored var replaceDirectory: ((Browser) -> Void)?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var pageNumber = 0
    @ObservationIgnored private var visited = false
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var manual = false
    @ObservationIgnored private var popup: NSWindow?
    @ObservationIgnored var present: ((Browser) -> Void)?

    init(sample: Bool, supplied: WKWebViewConfiguration? = nil, remember: Bool = false,
         session: Desktop? = nil) {
        #if DEBUG
        self.sample = sample
        library = sample ? .sample : (remember ? .remembered : .ephemeral)
        #else
        precondition(!sample)
        library = remember ? .remembered : .ephemeral
        #endif
        self.remember = remember
        self.session = session
        self.isChild = supplied != nil || session != nil
        let config = supplied ?? WKWebViewConfiguration()
        if supplied == nil {
            config.websiteDataStore = sample ? .nonPersistent() : (remember ? .default() : Self.liveStore)
            config.preferences.isElementFullscreenEnabled = true
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            config.mediaTypesRequiringUserActionForPlayback = []
        }
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 720), configuration: config)
        super.init()
        if !isChild {
            let bridge = DirectoryBridge()
            bridge.owner = self
            web.configuration.userContentController.add(bridge, contentWorld: .defaultClient, name: Directory.channel)
        }
        web.uiDelegate = self
        web.navigationDelegate = self
    }

    func start() {
        visited = false
        enabled = false
        manual = false
        #if DEBUG
        if sample {
            web.loadHTMLString(Sample.page, baseURL: nil)
            return
        }
        #endif
        web.load(URLRequest(url: Access.clients))
    }

    fileprivate func show(_ result: Listing, ticket: Int) {
        guard ticket == pageNumber, !loading, session == nil else { return }
        requiresSignIn = result.phase == "private"
        visited = visited || result.didVisit
        enabled = enabled || result.didEnable
        manual = manual || result.userTookOver
        if cards != result.cards { cards = result.cards }
        switch result.phase {
        case "private": note = "Use your password and verification method here, or continue in your browser for passkeys."
        case "opening": note = "Opening Clients…"
        case "enabling": note = "Showing Remote Desktops…"
        case "waiting": note = "Looking for Clients. If it doesn’t open automatically, select Clients in Site Manager."
        case "off": note = "Remote Desktops is off. Turn it on to see paired computers."
        default:
            note = cards.isEmpty ? "Waiting for desktop cards. Check your site and status filters."
                : "Click to locate a card. Double-click to open a separate window."
        }
    }

    func connect(_ item: Desktop) async {
        guard !loading, !connecting, session == nil, cards.contains(item) else { return }
        connectionIssue = nil
        if item.offline { note = "This computer is offline."; connectionIssue = note; return }
        if item.inUse {
            if !library.showWindow(item) { note = "This desktop is in use. Check its card in Site Manager." }
            return
        }
        connecting = true
        revision += 1
        pending = item
        defer { pending = nil; connecting = false }
        let originalPage = pageNumber
        let originalURL = web.url
        var alreadyPlaying = false
        if !sample && !item.hasAnchor {
            alreadyPlaying = await ViewerPaste.inlinePlayback(in: web)
            guard !loading, originalPage == pageNumber, pending == item else { return }
        }
        do {
            switch try await Directory.activate(item, in: web, sample: sample) {
            case .viewer(let url):
                guard originalPage == pageNumber, !loading, pending == item, cards.contains(item) else { return }
                let viewer = Browser(sample: false, remember: remember, session: item)
                viewer.viewerLaunch = url
                pending = nil
                if let present { present(viewer) } else { viewer.showWindow() }
                viewer.web.load(URLRequest(url: url))
                openedChild = true
                note = "Opened a window for \(item.name)."
                return
            case .clicked:
                break
            case .unavailable:
                await find()
                note = "The card changed or is unavailable. Check the desktop in Site Manager."
                connectionIssue = note
                return
            }
        } catch {
            // A same-tab navigation can replace the JS context before the result comes back.
            guard originalPage != pageNumber || pending == nil else {
                note = "Unable to open this card. Try it directly in Site Manager."
                connectionIssue = note
                return
            }
        }
        // An async popup consumes pending in the WebKit delegate. A click alone
        // (including one that only opens a preview) is no evidence of a session.
        let deadline = ContinuousClock.now + .seconds(4)
        var inline = false
        while pending != nil && !Task.isCancelled {
            if !loading {
                if sample {
                    #if DEBUG
                    inline = (try? await web.evaluateJavaScript(
                        "!!document.querySelector('[data-sample-viewer]')", contentWorld: .defaultClient
                    )) as? Bool == true
                    #endif
                } else if let url = web.url, url != originalURL, Access.viewerBase(url) != nil {
                    inline = true
                } else if !alreadyPlaying {
                    inline = await ViewerPaste.inlinePlayback(in: web)
                }
            }
            if pending == nil || inline || ContinuousClock.now >= deadline { break }
            try? await Task.sleep(for: .milliseconds(125))
        }
        guard !Task.isCancelled else { return }
        guard pending != nil else {
            note = "Opened a window for \(item.name)."
            return
        }
        guard inline else {
            note = "No viewer detected. Check the card in Site Manager."
            connectionIssue = note
            return
        }
        pending = nil
        // An inline viewer needs the actual page, including its current media and session.
        // Move that WebKit view to its own native window. Never replay a session URL.
        guard let replaceDirectory else {
            note = "The viewer opened in this window."
            return
        }
        self.replaceDirectory = nil
        session = item
        note = "Opening \(item.name)…"
        // An inline viewer keeps the same page. Retire its directory automation too.
        _ = try? await web.evaluateJavaScript("window.__deskSkiffStop?.()", contentWorld: .defaultClient)
        web.removeFromSuperview()
        let replacement = Browser(sample: sample, remember: remember)
        replaceDirectory(replacement)
        if let present { present(self) } else { showWindow() }
        replacement.start()
    }

    func find(_ item: Desktop? = nil) async {
        guard !loading else { return }
        revision += 1
        connectionIssue = nil
        let ticket = revision
        do {
            if let item {
                let found = try await Directory.reveal(item, in: web, sample: sample)
                guard ticket == revision else { return }
                if !found {
                    let current = try await Directory.scan(web, sample: sample)
                    guard ticket == revision else { return }
                    cards = current ?? []
                }
                if !found { note = "The card changed. Select a current desktop." }
                else if item.inUse { note = "Another viewer is using this desktop." }
                else if item.offline { note = "This computer is offline." }
                else { note = "Double-click the name or click the highlighted card to connect." }
            } else {
                let results = try await Directory.scan(web, sample: sample)
                guard ticket == revision else { return }
                cards = results ?? []
                note = cards.isEmpty
                    ? "No clear matches. Open Clients and enable Remote Desktops. You can always use the page directly."
                    : "Select a name to locate its card. Only rendered, unique matches are listed."
            }
        } catch {
            guard ticket == revision else { return }
            cards = []
            note = "Couldn’t read the cards. Use the page directly."
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        guard Access.permits(action.request.url, sample: sample) else {
            note = "Blocked a destination outside the allowed sites."
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if !response.isForMainFrame || Access.permits(response.response.url, sample: sample) { return .allow }
        note = "Blocked a redirect outside the allowed sites."
        return .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        cancelPaste()
        resetAudio()
        videoCheck?.cancel()
        videoPlaying = false
        revision += 1
        pageNumber += 1
        connectionIssue = nil
        cards = []
        note = ""
        origin = ""
        directoryFailed = false
        loading = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        origin = webView.url?.host() ?? ""
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        origin = webView.url?.host() ?? ""
        if let popup, viewerPlayback.recorded, viewerAddress != nil, web.url == Access.clients {
            popup.close()
            return
        }
        if popup != nil { observeViewer() }
        guard !isChild, session == nil else { return }
        guard sample || origin == Access.home.host() else {
            requiresSignIn = true
            note = "Use your password and verification method here. Passkeys require a browser."
            return
        }
        let ticket = pageNumber
        Task { [weak self] in
            guard let self, ticket == pageNumber, !loading, session == nil else { return }
            do {
                try await Directory.watch(web, sample: sample, ticket: ticket, visited: visited,
                                          enabled: enabled, manual: manual)
            } catch {
                if ticket == pageNumber { note = "Automatic discovery paused. Use Scan Cards to refresh." }
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failed(nil)
    }

    private func failed(_ error: Error?) {
        loading = false
        guard (error as? URLError)?.code != .cancelled else { return }
        directoryFailed = true
        cancelPaste()
        resetAudio()
        videoPlaying = false
        pageNumber += 1
        connectionIssue = nil
        cards = []
        note = "Loading failed. Reload or open a new window."
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard action.sourceFrame.isMainFrame, Access.permits(action.request.url, sample: sample) else {
            note = "Blocked a pop-up from an embedded frame or an unknown site."
            return nil
        }
        let child = Browser(sample: sample, supplied: configuration, remember: remember, session: pending)
        pending = nil
        if let present { present(child) }
        else { child.showWindow() }
        openedChild = true
        // WebKit needs the supplied configuration to maintain a window.opener relationship.
        return child.web
    }

    private func showWindow() {
        let window = ViewerWindow(contentRect: web.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.onPaste = { [weak self] repeating in
            self?.pasteFromMac(shortcut: true, repeating: repeating) ?? false
        }
        window.contentView = NSHostingView(rootView: PopupView(browser: self))
        window.title = session.map { $0.name + " · " + $0.site } ?? sampleTitle ?? "Site Manager"
        #if DEBUG
        if sample && session != nil { window.title += " (Sample)" }
        #endif
        window.center()
        popup = window
        if let session {
            library.register(window, for: session)
            if sample { library.record(session) }
        }
        Self.children[ObjectIdentifier(window)] = self
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        observeViewer()
    }

    var hasViewer: Bool { viewerAddress != nil && web.url == viewerAddress && origin == Access.home.host() }

    private func resetAudio() {
        audioRevision += 1
        audio = .unknown
    }

    func toggleAudio() async {
        guard !sample, popup != nil, videoPlaying, !loading, hasViewer,
              let address = viewerAddress, audio == .muted || audio == .unmuted else { return }
        audioRevision += 1
        let revision = audioRevision
        let result = await ViewerAudio.check(in: web, address: address, muted: audio == .unmuted)
        guard revision == audioRevision, web.url == address, hasViewer, videoPlaying else { return }
        audio = result
    }

    // A playing video is a better signal than a successful page load. Check again
    // after playback stops so the window also reflects a reconnect or disconnect.
    private func observeViewer() {
        guard !sample, !loading, let address = web.url, address.host() == Access.home.host() else { return }
        if viewerLaunch == nil { viewerLaunch = Access.viewerBase(address) }
        let launch = viewerLaunch
        guard launch != nil || session != nil else { return }
        videoCheck?.cancel()
        videoCheck = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, popup != nil else { return }
                let current = web.url
                let status: Bool
                if let launch {
                    if viewerPlayback.recorded, current == Access.clients {
                        popup?.close()
                        return
                    }
                    if let current, Access.matchesViewer(current, launch: launch) {
                        if viewerAddress != current {
                            cancelPaste()
                            resetAudio()
                            viewerAddress = current
                        }
                        let playback = await ViewerPaste.playback(in: web, address: current)
                        guard !Task.isCancelled else { return }
                        if waitingReason != playback.message { waitingReason = playback.message }
                        status = playback == .playing
                        if status {
                            let revision = audioRevision
                            let result = await ViewerAudio.check(in: web, address: current)
                            guard !Task.isCancelled else { return }
                            if revision == audioRevision && audio != result { audio = result }
                        }
                    } else {
                        viewerAddress = nil
                        status = false
                    }
                } else {
                    status = await ViewerPaste.inlinePlayback(in: web)
                }
                guard !Task.isCancelled, popup != nil else { return }
                let playing = status && !loading && web.url == current
                if !playing && audio != .unknown { resetAudio() }
                if videoPlaying != playing { videoPlaying = playing }
                if let session, viewerPlayback.recordFirstPlayback(playing: playing, sample: sample) {
                    library.record(session)
                    GitHubStarPrompt.shared.recordSession()
                }
                if videoPlaying && note.hasPrefix("Opening ") { note = "" }
                if launch == nil {
                    if videoPlaying && note.isEmpty { note = "Video playback detected" }
                    if !videoPlaying && note == "Video playback detected" { note = "" }
                }
                try? await Task.sleep(for: .seconds(videoPlaying ? 3 : 1))
            }
        }
    }

    private var webFocused: Bool {
        guard let responder = popup?.firstResponder as? NSView else { return false }
        return responder === web || responder.isDescendant(of: web)
    }

    // Only a native user action in this specific window can start a transfer.
    @discardableResult
    func pasteFromMac(shortcut: Bool = false, repeating: Bool = false) -> Bool {
        guard !sample, let popup, let address = viewerAddress,
              web.url == address, !loading else { return false }
        // Never forward the literal V to the remote machine if this window
        // cannot safely read the clipboard or the viewer has lost focus.
        guard popup.isKeyWindow else {
            showNotice("Activate this viewer to paste.")
            return true
        }
        guard !shortcut || webFocused else {
            showNotice("Click the remote desktop first.")
            return true
        }
        guard !repeating, !pasteBusy else { return true }
        clearNotice?.cancel()
        pasteNotice = ""
        pasteBusy = true
        let board = NSPasteboard.general
        let change = board.changeCount
        let currentPage = pageNumber
        pasteTask = Task { [weak self, weak popup] in
            guard let self, let popup else { return }
            let valid = {
                !Task.isCancelled && popup.isKeyWindow && self.popup === popup &&
                self.pageNumber == currentPage && self.web.url == address && !self.loading &&
                (!shortcut || self.webFocused)
            }
            let result = await ViewerPaste.deliver(in: web, address: address, board: board,
                                                  change: change, isCurrent: valid)
            guard !Task.isCancelled else { return }
            pasteBusy = false
            guard valid() else { return }
            if result == .editing {
                if shortcut && webFocused && board.changeCount == change {
                    _ = web.tryToPerform(#selector(NSText.paste(_:)), with: nil)
                } else {
                    showNotice("Click the remote desktop first.")
                }
                return
            }
            showNotice(result.message)
        }
        return true
    }

    private func showNotice(_ message: String) {
        pasteNotice = message
        clearNotice = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.pasteNotice = "" }
        }
    }

    private func cancelPaste() {
        pasteTask?.cancel()
        clearNotice?.cancel()
        pasteBusy = false
        pasteNotice = ""
    }

    func windowDidResignKey(_ notification: Notification) {
        cancelPaste()
    }

    func webViewDidClose(_ webView: WKWebView) {
        popup?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let popup else { return }
        library.unregister(popup)
        videoCheck?.cancel()
        resetAudio()
        cancelPaste()
        web.stopLoading()
        popup.contentView = nil
        Self.children[ObjectIdentifier(popup)] = nil
        self.popup = nil
    }
}
