import XCTest
import WebKit

final class ViewerAudioTests: XCTestCase {
    private let address = URL(string: "https://unifi.ui.com/clients/remote/example/site/demo/stream")!

    @MainActor
    private func page(_ html: String, url: URL) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 520), configuration: config)
        web.loadHTMLString("""
            <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; media-src blob:">
            <body>\(html)</body>
            """, baseURL: url)
        for _ in 0..<120 {
            if !web.isLoading && web.url == url { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        return web
    }

    @MainActor
    private func stream(audio: Bool = true) async throws -> WKWebView {
        let web = try await page("<video muted playsinline width=480 height=320></video>", url: address)
        // A canvas and a silent Web Audio destination create real tracks without
        // using hardware input, screen capture, a user account or a network.
        _ = try await web.callAsyncJavaScript("""
            const player = document.querySelector('video');
            window.canvas = document.createElement('canvas');
            const stream = canvas.captureStream(0);
            window.source = new AudioContext();
            window.output = source.createMediaStreamDestination();
            window.track = output.stream.getAudioTracks()[0];
            if (audio) stream.addTrack(track);
            player.muted = true;
            player.srcObject = stream;
            return true;
            """, arguments: ["audio": audio], contentWorld: .page)
        // Offscreen web views can suspend playback indefinitely. Simulate the
        // video clock only. WebKit owns the stream, tracks and mute state.
        _ = try await web.callAsyncJavaScript("""
            const video = document.querySelector('video');
            for (const [key,value] of Object.entries({paused:false,ended:false,readyState:4,currentTime:10,videoWidth:600}))
                Object.defineProperty(video,key,{value,configurable:true});
            return true;
            """, arguments: [:], contentWorld: .defaultClient)
        return web
    }

    @MainActor
    func testListenAndMuteControlOnlyThisViewer() async throws {
        let web = try await stream()
        let initial = await ViewerAudio.check(in: web, address: address)
        XCTAssertEqual(initial, .muted)
        let listen = await ViewerAudio.check(in: web, address: address, muted: false)
        XCTAssertEqual(listen, .unmuted)
        let playing = try await web.evaluateJavaScript("!document.querySelector('video').muted")
        XCTAssertEqual(playing as? Bool, true)
        let mute = await ViewerAudio.check(in: web, address: address, muted: true)
        XCTAssertEqual(mute, .muted)
    }

    @MainActor
    func testCanMuteWhileAudioSourcePauses() async throws {
        let web = try await stream()
        _ = try await web.evaluateJavaScript("document.querySelector('video').muted = false; track.enabled = false")
        let before = await ViewerAudio.check(in: web, address: address)
        XCTAssertEqual(before, .unmuted)
        let after = await ViewerAudio.check(in: web, address: address, muted: true)
        XCTAssertEqual(after, .waiting)
        let result = try await web.evaluateJavaScript("document.querySelector('video').muted && !track.enabled")
        XCTAssertEqual(result as? Bool, true)
    }

    @MainActor
    func testListenRestoresOnlySilentPlayerVolume() async throws {
        let web = try await stream()
        _ = try await web.evaluateJavaScript("document.querySelector('video').volume = 0")
        let initial = await ViewerAudio.check(in: web, address: address)
        XCTAssertEqual(initial, .muted)
        let listen = await ViewerAudio.check(in: web, address: address, muted: false)
        XCTAssertEqual(listen, .unmuted)
        let volume = try await web.evaluateJavaScript("document.querySelector('video').volume")
        XCTAssertEqual(volume as? Double, 0.5)
    }

    @MainActor
    func testVideoOnlyAndLateAudioTrack() async throws {
        let web = try await stream(audio: false)
        let missing = await ViewerAudio.check(in: web, address: address, muted: false)
        XCTAssertEqual(missing, .videoOnly)
        _ = try await web.evaluateJavaScript("document.querySelector('video').srcObject.addTrack(track)")
        let attached = await ViewerAudio.check(in: web, address: address)
        XCTAssertEqual(attached, .muted)
        _ = try await web.evaluateJavaScript("track.stop()")
        let ended = await ViewerAudio.check(in: web, address: address)
        XCTAssertEqual(ended, .videoOnly)
    }

    @MainActor
    func testRefusesChangedRouteOrLoginAndDoesNotEnableTracks() async throws {
        let web = try await stream()
        let changed = await ViewerAudio.check(in: web, address: Access.clients, muted: false)
        XCTAssertEqual(changed, .unknown)
        _ = try await web.evaluateJavaScript("track.enabled = false")
        let disabled = await ViewerAudio.check(in: web, address: address, muted: false)
        XCTAssertEqual(disabled, .waiting)
        _ = try await web.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend','<input type=password>')")
        let login = await ViewerAudio.check(in: web, address: address, muted: false)
        XCTAssertEqual(login, .unknown)
        let untouched = try await web.evaluateJavaScript("document.querySelector('video').muted && !track.enabled")
        XCTAssertEqual(untouched as? Bool, true)
    }
}
