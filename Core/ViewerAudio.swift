import WebKit

/// Audio carried by the remote video's own MediaStream. Observing a viewer never
/// starts sound. Only a click in that window may change its playback.
enum ViewerAudio: String {
    case unknown, videoOnly, waiting, muted, unmuted

    private static let script = #"""
        if (window !== window.top || location.origin !== 'https://unifi.ui.com' ||
            location.href !== address || document.querySelector('input[type=password],input[autocomplete=one-time-code]'))
            return 'unknown';
        const players = [...document.querySelectorAll('video')].filter(v => {
            const rect = v.getBoundingClientRect();
            return !v.paused && !v.ended && v.readyState >= 2 && v.currentTime > 0 &&
                v.videoWidth && rect.width >= 100 && rect.height > 0 &&
                getComputedStyle(v).visibility === 'visible' && !v.closest('[hidden],[inert]') &&
                v.srcObject instanceof MediaStream && v.srcObject.active &&
                v.srcObject.getVideoTracks().some(t => t.readyState === 'live');
        });
        if (players.length !== 1) return 'unknown';
        const player = players[0];
        const tracks = player.srcObject.getAudioTracks().filter(t => t.readyState === 'live');
        if (!tracks.length) return 'videoOnly';
        const ready = tracks.some(t => t.enabled && !t.muted);
        if (action === 'mute') player.muted = true;
        if (action === 'listen' && ready) {
            if (player.volume === 0) player.volume = 0.5;
            player.muted = false;
        }
        if (!player.muted && player.volume > 0) return 'unmuted';
        return ready ? 'muted' : 'waiting';
        """#

    @MainActor
    static func check(in web: WKWebView, address: URL, muted: Bool? = nil) async -> Self {
        guard Access.viewerBase(address) != nil, web.url == address, !web.isLoading,
              !Task.isCancelled else { return .unknown }
        let action = muted.map { $0 ? "mute" : "listen" } ?? "inspect"
        let value = try? await web.callAsyncJavaScript(script, arguments: [
            "address": address.absoluteString, "action": action
        ], contentWorld: .defaultClient)
        guard web.url == address, !web.isLoading, !Task.isCancelled,
              let raw = value as? String else { return .unknown }
        return Self(rawValue: raw) ?? .unknown
    }
}
