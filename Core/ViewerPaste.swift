import AppKit
import WebKit

// Key equivalents are handled only in this app's separate viewer windows.
// Other shortcuts, including Shift-Command-V, stay with AppKit and WebKit.
@MainActor
final class ViewerWindow: NSWindow {
    var onPaste: ((_ repeating: Bool) -> Bool)?

    static func isPaste(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift, .function])
        return event.type == .keyDown && modifiers == .command &&
            event.charactersIgnoringModifiers?.lowercased() == "v"
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if Self.isPaste(event), onPaste?(event.isARepeat) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        // Some responders send the key-down straight to the web view. Consume
        // the event here only if it didn't already end as a key equivalent.
        if Self.isPaste(event), onPaste?(event.isARepeat) == true { return }
        super.sendEvent(event)
    }
}

enum ViewerPaste {
    enum Failure: Error, Equatable {
        case noText, tooLarge, unsupported
    }

    // Read once per explicit user request. Never subscribe to the global pasteboard.
    @MainActor static func plainText(from board: NSPasteboard) throws -> String {
        guard board.types?.contains(.fileURL) != true,
              let text = board.string(forType: .string), !text.isEmpty else { throw Failure.noText }
        guard text.utf8.count <= 64 * 1024 else { throw Failure.tooLarge }
        guard !text.utf8.contains(0) else { throw Failure.unsupported }
        return text
    }

    enum Outcome: String {
        case sent, editing, notPlaying, changed, unsupported, noText, tooLarge, occupied, review, panelMissing

        var message: String {
            switch self {
            case .sent: "Sent to the viewer"
            case .editing: "A text field has focus."
            case .notPlaying: "Wait for remote video."
            case .changed: "Paste canceled. The target or clipboard changed."
            case .unsupported: "Use the viewer’s Clipboard control."
            case .panelMissing: "Couldn’t find the Clipboard text box and Paste button."
            case .noText: "Copy plain text first."
            case .tooLarge: "Copy a smaller selection."
            case .occupied: "Finish the current Clipboard entry first."
            case .review: "Check the viewer’s Clipboard panel before trying again."
            }
        }
    }

    private static let checks = #"""
        if (window !== window.top || location.origin !== 'https://unifi.ui.com' ||
            location.href !== address) return 'changed';
        const visible = e => e && e.getBoundingClientRect().width > 0 &&
            e.getBoundingClientRect().height > 0 && getComputedStyle(e).visibility === 'visible' &&
            !e.closest('[hidden],[aria-hidden=true],[inert]');
        function mediaState() {
            const videos = [...document.querySelectorAll('video')];
            if (!videos.length) return 'noVideo';
            let state = 'notPlaying';
            for (const e of videos) {
                if (e.paused || e.ended || e.readyState < 2 || e.currentTime <= 0 || !e.videoWidth) continue;
                if (e.getBoundingClientRect().width < 100) { state = 'offscreen'; continue; }
                if (operation === 'inline' && !e.srcObject) continue;
                if (e.srcObject?.active === false) { state = 'inactive'; continue; }
                return 'playing';
            }
            return state;
        }
        const playing = () => mediaState() === 'playing';
        if (operation === 'inline') return playing();
        if (operation === 'status') return mediaState();
        const active = document.activeElement;
        const editing = visible(active) && (active?.isContentEditable ||
            active?.matches('input,textarea,select,[role=textbox],iframe'));
        if (operation === 'probe' && editing) return 'editing';
        if (!playing() || document.querySelector('input[type=password],input[autocomplete=one-time-code]'))
            return 'notPlaying';
        """#

    // Keep panel discovery separate from the only call that carries the user's text.
    // Match named controls on the active viewer, never a generic page text field.
    private static let panel = #"""
        const controls = 'button,[role=button]';
        const fields = 'textarea,input[type=text],[role=textbox][contenteditable=true]';
        const disabled = e => e.closest(':disabled,[aria-disabled=true],[inert],[aria-busy=true]');
        const label = e => (e.getAttribute('aria-label') ||
            document.getElementById(e.getAttribute('aria-labelledby'))?.innerText || e.title ||
            e.getAttribute('data-tooltip') || e.innerText || '').trim().replace(/\s+/g,' ');
        const buttons = root => [...root.querySelectorAll(controls)].filter(visible);
        const toggles = buttons(document).filter(e => /^Clipboard$/i.test(label(e)) && !disabled(e));
        if (toggles.length > 1) return 'unsupported';
        const toggle = toggles[0];
        const expanded = () => toggle?.getAttribute('aria-expanded') === 'true' ||
            toggle?.getAttribute('aria-pressed') === 'true';
        const visibleFields = () => [...document.querySelectorAll(fields)].filter(visible);
        const read = field => field.isContentEditable ? field.innerText : field.value;
        const action = e => /^(Paste( (as text|text|to (remote|computer|remote desktop)))?|Send( text| to remote)?|Type text)$/i.test(label(e));
        function target() {
            const inputs = visibleFields();
            if (inputs.length !== 1) return null;
            const field = inputs[0];
            if (field.readOnly || disabled(field) || field.closest('[role=search]')) return null;
            for (let root = field.parentElement; root && root !== document.body; root = root.parentElement) {
                if (toggle && root.contains(toggle)) break;
                const matches = buttons(root).filter(action);
                if (matches.length > 1) return null;
                if (matches.length === 1) {
                    const named = /clipboard|paste/i.test(
                        [root.getAttribute('aria-label'),field.getAttribute('aria-label'),field.placeholder,
                         root.querySelector('h1,h2,h3,[role=heading]')?.innerText].join(' '));
                    // The live popover is a sibling of the viewer. The Clipboard
                    // toggle can become hidden while the popover is mounted.
                    const associated = root.id && toggle?.getAttribute('aria-controls') === root.id;
                    const live = field.matches('textarea') &&
                        [field.placeholder,field.getAttribute('aria-label')].some(s => /^Input your text here/i.test(s || '')) &&
                        /^Paste$/i.test(label(matches[0])) && buttons(root).some(e => /^(Close|Detach|Attach)$/i.test(label(e)));
                    if (live) {
                        const close = buttons(root).filter(e => /^Close$/i.test(label(e)));
                        return {field, button:matches[0], close:close.length === 1 ? close[0] : null};
                    }
                    if (associated || (expanded() && named) ||
                        (named && /^Paste/i.test(label(matches[0]))) ||
                        (expanded() && !field.closest('form') && /^(Paste|Type text|Send text)/i.test(label(matches[0]))))
                        return {field, button: matches[0]};
                }
            }
            return null;
        }
        if (operation === 'probe') {
            if (target()) return 'ready';
            if (!toggle || visibleFields().length || document.querySelector('dialog[open],[role=alertdialog]'))
                return 'unsupported';
            return 'ready';
        }
        if (operation === 'prepare') {
            if (editing) return 'editing';
            let pair = target(), opened = false;
            if (!pair && toggle && !expanded() && !visibleFields().length) {
                opened = true;
                toggle.click();
                for (let n = 0; n < 24 && !pair; n++) {
                    await new Promise(resolve => setTimeout(resolve, 35));
                    if (location.href !== address || !playing()) return 'changed';
                    pair = target();
                }
            }
            if (!pair) return 'panelMissing';
            if (read(pair.field)) return 'occupied';
            window.__deskSkiffPaste = {...pair, opened};
            return 'prepared';
        }
        if (operation !== 'fill' && operation !== 'send') return 'unsupported';
        const previous = window.__deskSkiffPaste;
        delete window.__deskSkiffPaste;
        const pair = target();
        if (!pair || pair.field !== previous?.field ||
            (editing && active !== pair.field)) return 'changed';
        const {field,button} = pair;
        const value = contents.replace(/\r\n?/g, '\n');
        if (operation === 'send') {
            if (read(field) !== value || !visible(button) || disabled(button) || !action(button))
                return 'review';
            button.click();
            // The real viewer keeps the panel open, shrinking the remote desktop.
            // Only close our own panel once the site clears it. Never close a
            // pre-existing editor or discard a draft, even during a second paste.
            if (previous.opened && pair.close && pair.close === previous.close) {
                for (let n = 0; n < 12; n++) {
                    await new Promise(resolve => setTimeout(resolve, 30));
                    if (location.href !== address || !playing()) break;
                    const after = target();
                    if (after?.field !== field || after.close !== pair.close) break;
                    if (!read(field) && disabled(after.button) && !disabled(after.close)) {
                        after.close.click();
                        break;
                    }
                    if (read(field) !== value) break;
                }
            }
            return 'sent';
        }
        if (read(field)) return 'occupied';
        if (button !== previous.button) return 'changed';
        if ((field.maxLength >= 0 && value.length > field.maxLength) ||
            (field.tagName === 'INPUT' && value.includes('\n'))) return 'tooLarge';
        if (field.isContentEditable) field.innerText = value;
        else field.value = value;
        field.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertFromPaste',data:value}));
        // Give the site time to update the disabled Paste button after input.
        for (let i = 0; i < 20; ++i) {
            await new Promise(resolve => setTimeout(resolve, 20));
            if (location.href !== address || !playing() || read(field) !== value) return 'review';
            const updated = target();
            if (updated?.field === field && !disabled(updated.button)) {
                window.__deskSkiffPaste = {...updated, opened:previous.opened};
                return 'filled';
            }
        }
        return 'review';
        """#

    @MainActor private static func evaluate(_ operation: String, in web: WKWebView,
                                            address: URL, text: String = "") async throws -> String {
        guard Access.viewerBase(address) != nil, web.url == address,
              !web.isLoading, !Task.isCancelled else { return "changed" }
        let script = operation == "status" ? checks : checks + "\n" + panel
        return try await web.callAsyncJavaScript(script, arguments: [
            "address": address.absoluteString, "operation": operation, "contents": text
        ], contentWorld: .defaultClient) as? String ?? "unsupported"
    }

    enum Playback: String {
        case playing, noVideo, notPlaying, offscreen, inactive, changed, loading, unavailable

        var message: String {
            switch self {
            case .playing: "Video playing"
            case .noVideo: "Waiting for a video stream"
            case .notPlaying: "Waiting for playback"
            case .offscreen: "Video display hidden"
            case .inactive: "Media stream inactive"
            case .changed: "Viewer address changed"
            case .loading: "Viewer still loading"
            case .unavailable: "Unable to check playback"
            }
        }
    }

    @MainActor static func playback(in web: WKWebView, address: URL) async -> Playback {
        if web.isLoading { return .loading }
        guard let result = try? await evaluate("status", in: web, address: address) else { return .unavailable }
        return Playback(rawValue: result) ?? .unavailable
    }

    @MainActor static func playing(in web: WKWebView, address: URL) async -> Bool {
        await playback(in: web, address: address) == .playing
    }

    // Continue reporting inline media without giving these pages access to paste.
    @MainActor static func inlinePlayback(in web: WKWebView) async -> Bool {
        guard let url = web.url, url.host() == Access.home.host(), Access.permits(url, sample: false) else { return false }
        let result = try? await web.callAsyncJavaScript(checks, arguments: [
            "address": url.absoluteString, "operation": "inline"
        ], contentWorld: .defaultClient)
        return result as? Bool == true
    }

    @MainActor static func deliver(in web: WKWebView, address: URL, board: NSPasteboard,
                                   change: Int, isCurrent: () -> Bool) async -> Outcome {
        func current() -> Bool {
            isCurrent() && !Task.isCancelled && web.url == address && board.changeCount == change
        }
        do {
            guard current() else { return .changed }
            let result = try await evaluate("probe", in: web, address: address)
            guard current() else { return .changed }
            guard result == "ready" else { return Outcome(rawValue: result) ?? .unsupported }
            let text = try plainText(from: board)
            guard current() else { return .changed }
            let prepared = try await evaluate("prepare", in: web, address: address)
            guard current() else { return .changed }
            guard prepared == "prepared" else { return Outcome(rawValue: prepared) ?? .unsupported }
            let filled = try await evaluate("fill", in: web, address: address, text: text)
            guard current() else { return .review }
            guard filled == "filled" else { return Outcome(rawValue: filled) ?? .review }
            // Never retry a send. A dismissed popover or a navigation can race the reply.
            let sent = try await evaluate("send", in: web, address: address, text: text)
            return Outcome(rawValue: sent) ?? .review
        } catch Failure.noText { return .noText }
        catch Failure.tooLarge { return .tooLarge }
        catch Failure.unsupported { return .unsupported }
        catch { return .review }
    }
}
