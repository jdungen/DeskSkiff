import SwiftUI
import WebKit

// A hidden WKWebView can suspend Site Manager's live updates. Keep it
// rendered behind the opaque native gallery, with no keyboard or pointer focus.
private final class WebContainer: NSView {
    var covered = false
    override func hitTest(_ point: NSPoint) -> NSView? {
        covered ? nil : super.hitTest(point)
    }
    override func accessibilityChildren() -> [Any]? {
        covered ? [] : super.accessibilityChildren()
    }
}

struct WebContent: NSViewRepresentable {
    let browser: Browser
    var covered = false
    func makeNSView(context: Context) -> NSView {
        // The container belongs to SwiftUI. Its web view can move into a session window.
        let container = WebContainer(frame: browser.web.frame)
        browser.web.frame = container.bounds
        browser.web.autoresizingMask = [.width, .height]
        container.addSubview(browser.web)
        return container
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        // Keep the directory loaded at its full size for live card discovery.
        guard let container = nsView as? WebContainer, container.covered != covered else { return }
        if covered, let focus = nsView.window?.firstResponder as? NSView,
           focus.isDescendant(of: nsView) {
            nsView.window?.makeFirstResponder(nil)
        }
        container.covered = covered
    }
}

struct PopupView: View {
    let browser: Browser
    var body: some View {
        VStack(spacing: 0) {
            if !browser.sample {
                if browser.hasViewer {
                    ViewerHeader(origin: browser.origin, playing: browser.videoPlaying,
                                 busy: browser.pasteBusy, notice: browser.pasteNotice, waiting: browser.waitingReason) {
                        browser.pasteFromMac()
                    }
                } else {
                    Text(verbatim: browser.origin.isEmpty ? "Site Manager window" : browser.origin)
                        .font(.caption).foregroundStyle(.secondary).padding(5)
                }
                if !browser.note.isEmpty {
                    Text(verbatim: browser.note)
                        .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 5)
                }
                Divider()
            }
            WebContent(browser: browser)
        }
    }
}

private struct ViewerHeader: View {
    let origin: String
    let playing: Bool
    let busy: Bool
    let notice: String
    var waiting = "Waiting for video"
    let onPaste: () -> Void

    private var status: String {
        if !notice.isEmpty { return notice }
        if busy { return "Preparing paste…" }
        return playing ? "Video playing" : waiting
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: origin)
                .foregroundStyle(.secondary)
            HStack(spacing: 5) {
                Circle().fill(playing ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)
                Text(verbatim: status)
            }
            .help(status)
            .layoutPriority(1)
            Spacer(minLength: 0)
            Button(action: onPaste) {
                Label("Paste Text  ⌘V", systemImage: "doc.on.clipboard")
            }
            .accessibilityLabel("Paste Text to Remote Desktop")
            .disabled(!playing || busy)
            .help("Paste plain text from this Mac into the active remote desktop (⌘V).")
            .layoutPriority(2)
        }
        .font(.callout)
        .lineLimit(1)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

#Preview("Viewer controls") {
    VStack(spacing: 0) {
        ViewerHeader(origin: "unifi.ui.com", playing: true, busy: false, notice: "") {}
        Divider()
        ViewerHeader(origin: "unifi.ui.com", playing: true, busy: false, notice: "Sent to the viewer") {}
        Divider()
        ViewerHeader(origin: "unifi.ui.com", playing: false, busy: false, notice: "") {}
    }.frame(width: 620)
}
