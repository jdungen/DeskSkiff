import SwiftUI

extension CollectionFilter {
    var title: String {
        switch self {
        case .all: "All Machines"
        case .favorites: "Favorites"
        case .recent: "Recent"
        case .sessions: "Open Sessions"
        case .site(let site): site
        }
    }

    var symbol: String {
        switch self {
        case .all: "desktopcomputer"
        case .favorites: "star"
        case .recent: "clock"
        case .sessions: "macwindow.on.rectangle"
        case .site: "building.2"
        }
    }

    var hint: String {
        switch self {
        case .favorites: "Click the star on a machine to add it here."
        case .recent: "Machines appear here after a session starts."
        case .sessions: "Double-click a machine to open a session."
        default: "Check your site and status filters in Site Manager."
        }
    }
}

struct GallerySidebar: View {
    let browser: Browser
    let machines: [Desktop]
    @Binding var filter: CollectionFilter
    @Binding var query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search machines or sites", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .padding(8).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 9))
            .padding(.horizontal, 14).padding(.top, 10)
            List(selection: $filter) {
                Section("Library") {
                    row(.all)
                    row(.favorites)
                    row(.recent)
                    row(.sessions)
                }
                Section("Sites") {
                    ForEach(Set(machines.map(\.site)).sorted(), id: \.self) { site in row(.site(site)) }
                }
            }
            .listStyle(.sidebar)
            HStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("DeskSkiff").fontWeight(.medium)
                    Text(browser.sampleTitle ?? "Version " + appVersion)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
    }

    private func row(_ collection: CollectionFilter) -> some View {
        Label(collection.title, systemImage: collection.symbol)
            .badge(browser.library.filtered(machines, by: collection).count)
            .tag(collection)
    }
}

struct Gallery: View {
    let browser: Browser
    let items: [Desktop]
    let filter: CollectionFilter
    @Binding var query: String
    @Binding var selected: Desktop.ID?
    let listMode: Bool
    let locate: (Desktop) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if items.isEmpty {
                if !query.isEmpty {
                    ContentUnavailableView {
                        Label("No matching machines", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another name or site in \(filter.title).")
                    } actions: {
                        Button("Clear Search") { query = "" }
                    }
                } else {
                    ContentUnavailableView(filter.title, systemImage: filter.symbol, description: Text(filter.hint))
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: listMode ? 9 : 20) {
                        ForEach(items) { item in
                            MachineTile(browser: browser, item: item, selected: $selected, compact: listMode) {
                                locate(item)
                            }
                        }
                    }
                    .padding(24)
                }
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: browser.connecting ? "arrow.triangle.2.circlepath" : "cursorarrow.click")
                Text(verbatim: footer).lineLimit(2)
                Spacer()
                if filter == .recent, !browser.library.recent.isEmpty {
                    Button("Clear Recent") { browser.library.clearRecent() }.buttonStyle(.borderless)
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 20).padding(.vertical, 11)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    private var columns: [GridItem] {
        listMode ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 245, maximum: 380), spacing: 20)]
    }

    private var footer: String {
        if browser.connecting { return "Opening session…" }
        if let problem = browser.connectionIssue { return problem }
        #if DESKSKIFF_SAMPLE
        if browser.sample { return "Double-click to open a sample window. No computer will be contacted." }
        #endif
        return "Double-click a machine to open it in its own window."
    }
}

private struct MachineTile: View {
    let browser: Browser
    let item: Desktop
    @Binding var selected: Desktop.ID?
    let compact: Bool
    let locate: () -> Void

    private var library: MachineLibrary { browser.library }
    private var isFavorite: Bool { library.favorites.contains(item.id) }
    private var isOpen: Bool { library.hasWindow(item) }
    private var busy: Bool { item.inUse && !isOpen }
    private var status: String {
        if isOpen { return "Window open" }
        #if DESKSKIFF_SAMPLE
        if browser.sample { return "Sample" }
        #endif
        return busy ? "In use" : item.offline ? "Offline" : "Available"
    }
    private var needsManager: Bool { !isOpen && (busy || item.offline) }
    private var actionTitle: String { isOpen ? "Show" : needsManager ? "Locate" : "Connect" }
    private var favoriteTitle: String { isFavorite ? "Remove from Favorites" : "Add to Favorites" }

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 14) {
                    target
                    statusLabel
                    favorite
                    action
                }
                .padding(10)
            } else {
                ZStack(alignment: .topTrailing) {
                    target
                    HStack {
                        statusLabel
                        Spacer()
                        favorite
                    }
                    .padding(11)
                    action.padding(14).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(.rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(selected == item.id ? Color.accentColor : Color.primary.opacity(0.09),
                              lineWidth: selected == item.id ? 2.5 : 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.055), radius: 4, y: 2)
        .contextMenu {
            if isOpen { Button("Show Session", action: activate) }
            Button("Connect in New Window") { Task { await browser.connect(item) } }
                .disabled(item.inUse || item.offline || browser.connecting || !browser.cards.contains(item))
            Button("Locate Card in Site Manager", action: locate)
            Divider()
            Button(favoriteTitle) { library.toggleFavorite(item) }
        }
    }

    private var target: some View {
        Button { selected = item.id } label: {
            Group {
                if compact {
                    HStack(spacing: 14) {
                        Seascape(name: item.name).frame(width: 95, height: 56).clipShape(.rect(cornerRadius: 9))
                        caption
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Seascape(name: item.name).aspectRatio(1.78, contentMode: .fit)
                        caption.padding(.horizontal, 15).padding(.trailing, 88).frame(height: 66)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { activate() })
        .onKeyPress(.return) { activate(); return .handled }
        .accessibilityLabel(Text(verbatim: "\(item.name), \(item.site), \(status)"))
        .accessibilityAction(named: Text(actionTitle), activate)
        .help(needsManager ? "Double-click to locate the card in Site Manager." : "Double-click to open \(item.name).")
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.name).font(.headline).lineLimit(1)
            Text(verbatim: item.site).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var statusLabel: some View {
        HStack(spacing: 6) {
            Circle().fill(isOpen ? Color.blue : busy ? .orange : (browser.sample || item.offline) ? .gray : .green)
                .frame(width: 7, height: 7)
            Text(verbatim: status).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 10).frame(height: 25).background(.regularMaterial, in: Capsule())
        .allowsHitTesting(false)
    }

    private var favorite: some View {
        Button { library.toggleFavorite(item) } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? Color.orange : .primary)
                .frame(width: 27, height: 27).background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(favoriteTitle) · \(item.name)"))
        .help(favoriteTitle)
    }

    private var action: some View {
        Button(actionTitle, action: activate)
            .buttonStyle(.bordered)
            .disabled(browser.connecting && !isOpen)
            .help("\(actionTitle) \(item.name)")
    }

    private func activate() {
        selected = item.id
        if library.showWindow(item) { return }
        if needsManager { locate(); return }
        Task { await browser.connect(item) }
    }
}

#if DESKSKIFF_SAMPLE
#Preview("All Machines") {
    @Previewable @State var browser: Browser = {
        let sample = Browser(sample: true)
        sample.cards = ["Aurora", "Ember", "Quartz"].map {
            Desktop(name: $0, site: "Demo Studio", hasAnchor: false, linkID: nil)
        }
        return sample
    }()
    WorkspaceView(browser: browser).frame(width: 1240, height: 640)
}
#endif
