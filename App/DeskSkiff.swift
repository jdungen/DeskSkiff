import SwiftUI
import WebKit

@main struct DeskSkiffApp: App {
    private static let updates = Updates()

    var body: some Scene {
        WindowGroup("DeskSkiff", for: WindowRequest.self) { $request in
            StartView(request: $request)
                .frame(minWidth: 920, minHeight: 550)
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            AboutCommands()
            DirectoryCommands()
            UpdateCommands(updates: Self.updates)
        }

        Window("About DeskSkiff", id: AboutDeskSkiff.windowID) {
            AboutDeskSkiff(prompt: .shared)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

private struct DirectoryCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Show Welcome Window") { openWindow(value: WindowRequest.welcome) }
        }
        CommandGroup(after: .help) {
            Button("Offline Sample") { openWindow(value: WindowRequest.sample) }
        }
    }
}

private struct StartView: View {
    @Binding var request: WindowRequest?
    @State private var launch: DirectoryLaunch?
    @State private var browser: Browser?
    @AppStorage(DirectoryLaunch.rememberKey) private var remember = false

    var body: some View {
        if let browser {
            WorkspaceView(browser: browser, restoring: launch == .remembered)
                .id(ObjectIdentifier(browser))
                .onAppear {
                    browser.replaceDirectory = { replacement in self.browser = replacement }
                }
                .onDisappear { browser.replaceDirectory = nil }
        } else if launch == .welcome {
            welcome
        } else {
            ProgressView("Finding computers…")
                .onAppear {
                    // Resolve once per window. Editing the toggle on Welcome must
                    // never initiate a connection or restart another window.
                    guard launch == nil else { return }
                    let route = DirectoryLaunch(request: request)
                    launch = route
                    if let session = route.makeBrowser() { open(session) }
                }
        }
    }

    private var welcome: some View {
        VStack(spacing: 22) {
            VStack(spacing: 7) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 106, height: 106)
                Text("DeskSkiff").font(.system(size: 34, weight: .bold))
                Text(appVersion).font(.caption).foregroundStyle(.secondary)
                Text("Find and open remote desktops across your sites.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 14) {
                Button("Open Site Manager") {
                    request = nil
                    open(Browser(sample: false, remember: remember))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                Text("Sign in with your password and verification method. The gallery opens as soon as DeskSkiff finds your desktops.")
                    .foregroundStyle(.secondary)
                Toggle("Remember sign-in on this Mac", isOn: $remember)
                    .help("Use a persistent web profile. Turn this off to open private windows instead. Sign out in the site to end a saved session.")
                Text(remember ? "Open my computers automatically and save sign-in, favorites and recent machine names on this Mac." : "Private windows share a sign-in until you quit.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(spacing: 8) {
                Link(destination: Access.clients) {
                    Label("Open in Browser for Passkeys", systemImage: "safari")
                }
                Text("Passkey sessions stay in the browser. They don’t sign you in here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button("Try Offline Sample", systemImage: "desktopcomputer") {
                request = .sample
                open(Browser(sample: true))
            }
            .help("Explore the gallery with fictional computers. No sign-in required.")
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 398)
        .padding(24)
    }

    private func open(_ session: Browser) {
        browser = session
        session.start()
    }
}

private struct DirectorySidebar: View {
    let browser: Browser
    @State private var query = ""
    @State private var selection: Desktop?
    private var matches: [Desktop] {
        guard !query.isEmpty else { return browser.cards }
        return browser.cards.filter { $0.name.localizedCaseInsensitiveContains(query) ||
                                      $0.site.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Filter by name or site", text: $query)
                .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.top, 10)
            HStack {
                Text("Remote Desktops")
                Spacer()
                if !browser.cards.isEmpty { Text(matches.count, format: .number).monospacedDigit() }
            }
            .font(.caption.bold()).foregroundStyle(.secondary)
            .padding(.horizontal, 15)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(matches) { item in
                        Button {
                            selection = item
                            Task { await browser.find(item) }
                        } label: {
                            HStack {
                                Image(systemName: "desktopcomputer")
                                VStack(alignment: .leading) {
                                    Text(verbatim: item.name).fontWeight(.medium)
                                    Text(verbatim: item.site).font(.caption).opacity(0.78)
                                }
                                Spacer()
                                if item.hasAnchor {
                                    Image(systemName: "link").help("Site Manager provides a link for this desktop.")
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .foregroundStyle(selection == item ? Color.white : Color.primary)
                            .background(selection == item ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Keep activation on the same native control as the row label.
                        .simultaneousGesture(TapGesture(count: 2).onEnded {
                            Task { await browser.connect(item) }
                        })
                        .contextMenu {
                            Button("Connect in New Window") { Task { await browser.connect(item) } }
                            Button("Locate Card") { Task { await browser.find(item) } }
                        }
                        .help("Click to locate. Double-click to open a separate window.")
                        .accessibilityLabel(Text(verbatim: item.name + ", " + item.site))
                        .accessibilityAction(named: "Connect") { Task { await browser.connect(item) } }
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                if matches.isEmpty {
                    Text(!query.isEmpty ? "No matching desktops" :
                         browser.loading ? "Loading…" : "Waiting for desktops")
                        .font(.callout).foregroundStyle(.secondary).padding(.top, 24)
                }
            }
            Button("Connect", systemImage: "macwindow.badge.plus") {
                if let item = selection { Task { await browser.connect(item) } }
            }
            .disabled(browser.connecting || browser.loading || !matches.contains(where: { $0 == selection }))
            .padding(.horizontal, 14)
            if !browser.sample {
                Link(destination: Access.clients) {
                    Label("Use Passkey in Browser", systemImage: "safari")
                }
                .font(.callout).padding(.horizontal, 14)
                .help("Starts a separate browser session. Your browser login stays there.")
            }
            if browser.openedChild {
                Label("New window detected", systemImage: "macwindow.on.rectangle")
                    .font(.callout).padding(.horizontal, 14)
            }
            Text(verbatim: browser.note).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14)
            Divider()
            Text("⌘N opens another window.").font(.caption)
                .foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 14)
        }
    }
}


let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

struct WorkspaceView: View {
    let browser: Browser
    @State private var restoring: Bool
    @State private var managerRequested = false
    @State private var filter: CollectionFilter = .all
    @State private var query = ""
    @State private var selected: Desktop.ID?
    @State private var listMode = false

    init(browser: Browser, restoring: Bool = false) {
        self.browser = browser
        _restoring = State(initialValue: restoring)
    }

    private var machines: [Desktop] { browser.library.machines(browser.cards) }
    private var signedInDirectory: Bool {
        browser.sample || (browser.origin == Access.home.host() && !browser.loading && !browser.requiresSignIn)
    }
    private var showingGallery: Bool {
        signedInDirectory && !managerRequested && !machines.isEmpty
    }
    private var matches: [Desktop] { browser.library.filtered(machines, by: filter, query: query) }

    var body: some View {
        NavigationSplitView {
            GeometryReader { bounds in
                Group {
                    if showingGallery {
                        GallerySidebar(browser: browser, machines: machines, filter: $filter, query: $query)
                    } else {
                        DirectorySidebar(browser: browser)
                    }
                }
                .frame(width: bounds.size.width, height: bounds.size.height, alignment: .topLeading)
            }
            .navigationSplitViewColumnWidth(min: 205, ideal: 245, max: 330)
        } detail: {
            ZStack {
                WebContent(browser: browser, covered: showingGallery || restoring)
                    .allowsHitTesting(!showingGallery && !restoring)
                    .accessibilityHidden(showingGallery || restoring)
                if showingGallery {
                    Gallery(browser: browser, items: matches, filter: filter, query: $query,
                            selected: $selected, listMode: listMode) { item in
                        managerRequested = true
                        Task { await browser.find(item) }
                    }
                }
            }
            .navigationTitle(showingGallery ? filter.title : "DeskSkiff " + appVersion)
            .navigationSubtitle(showingGallery ? gallerySubtitle : (browser.sample ? "Offline Sample" : browser.origin))
            .toolbar {
                if showingGallery {
                    Picker("View", selection: $listMode) {
                        Label("Gallery", systemImage: "square.grid.2x2").tag(false)
                        Label("List", systemImage: "list.bullet").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    Button("Scan Cards", systemImage: "arrow.clockwise") { Task { await browser.find() } }
                        .help("Refresh the desktop list from Site Manager")
                        .disabled(browser.connecting)
                    Button("Site Manager", systemImage: "globe") { managerRequested = true }
                        .labelStyle(.titleAndIcon)
                } else {
                    if signedInDirectory && !machines.isEmpty {
                        Button("Gallery", systemImage: "square.grid.2x2") { managerRequested = false }
                            .labelStyle(.titleAndIcon)
                    }
                    if browser.loading { ProgressView().controlSize(.small) }
                    Button("Back", systemImage: "chevron.left") { browser.web.goBack() }
                        .help("Go back in this window")
                    Button("Reload", systemImage: "arrow.clockwise") {
                        if browser.sample || browser.web.url == nil { browser.start() }
                        else { browser.web.reload() }
                    }
                    if !browser.sample {
                        Button("Clients", systemImage: "desktopcomputer") { browser.start() }
                            .help("Return to the Clients page")
                            .disabled(browser.loading || browser.origin != Access.home.host())
                    }
                    Button("Scan Cards", systemImage: "viewfinder") {
                        Task { await browser.find() }
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(browser.loading || !signedInDirectory)
                }
            }
        }
        .disabled(restoring)
        .accessibilityHidden(restoring)
        .overlay {
            if restoring {
                VStack(spacing: 18) {
                    ProgressView("Finding computers…")
                    Button("Show Site Manager") { restoring = false }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.background)
                .task {
                    // Let the user inspect an empty directory or an unexpected page.
                    do { try await Task.sleep(for: .seconds(6)) } catch { return }
                    restoring = false
                }
            }
        }
        .onChange(of: showingGallery || browser.requiresSignIn || browser.directoryFailed, initial: true) { _, ready in
            if ready { restoring = false }
        }
        .onChange(of: browser.requiresSignIn) {
            if browser.requiresSignIn {
                managerRequested = false
                query = ""
                selected = nil
                filter = .all
            }
        }
        .onChange(of: machines.map(\.site)) {
            if case .site(let site) = filter, !machines.contains(where: { $0.site == site }) { filter = .all }
        }
    }

    private var gallerySubtitle: String {
        let count = matches.count == 1 ? "1 machine" : "\(matches.count) machines"
        return browser.sample ? "Offline Sample · " + count : count
    }
}

#Preview("Offline Directory") {
    @Previewable @State var browser = Browser(sample: true)
    WorkspaceView(browser: browser)
        .frame(width: 1220, height: 730)
        .task { browser.start() }
}


#Preview("Welcome") {
    StartView(request: .constant(.welcome)).frame(width: 960, height: 650)
}
