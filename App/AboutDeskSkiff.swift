import SwiftUI

struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About DeskSkiff") { openWindow(id: AboutDeskSkiff.windowID) }
            StarButton(title: "Star DeskSkiff on GitHub", prompt: .shared)
        }
    }
}

private struct StarButton: View {
    @Environment(\.openURL) private var openURL
    let title: String
    let prompt: GitHubStarPrompt

    var body: some View {
        Button(title, systemImage: "star") {
            prompt.requestStar { openURL($0) }
        }
        .help("Open the DeskSkiff repository in your browser to add a star.")
    }
}

struct AboutDeskSkiff: View {
    static let windowID = "about-deskskiff"
    @Environment(\.scenePhase) private var phase
    let prompt: GitHubStarPrompt
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 4) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 92, height: 92)
                    .accessibilityHidden(true)
                Text("DeskSkiff").font(.title.bold())
                Text("Version \(appVersion) (\(build))")
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
            if prompt.visible {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Enjoying DeskSkiff?", systemImage: "star.fill")
                        .font(.headline).foregroundStyle(.tint)
                    Text("If DeskSkiff makes it easier to get to your computers, would you give it a star on GitHub? I’ll only ask once.")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        StarButton(title: "Star on GitHub", prompt: prompt)
                            .buttonStyle(.borderedProminent)
                        Button("No Thanks", action: prompt.dismiss)
                    }
                }
                .padding(16)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityIdentifier("github-star-note")
            } else {
                StarButton(title: "Star DeskSkiff on GitHub", prompt: prompt)
            }
            Link("Report an Issue", destination: GitHubStarPrompt.repository.appending(path: "issues"))
        }
        .padding(24)
        .frame(width: 400)
        .onChange(of: phase, initial: true) {
            if phase == .active { prompt.showInAboutIfDue() }
        }
        .onDisappear { prompt.dismiss() }
    }
}

#Preview("Star request") {
    @Previewable @State var previewPrompt: GitHubStarPrompt = {
        let suite = "DeskSkiff.AboutPreview"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = GitHubStarPrompt(defaults: defaults)
        for _ in 0..<5 { model.recordSession() }
        model.showInAboutIfDue()
        defaults.removePersistentDomain(forName: suite)
        return model
    }()
    AboutDeskSkiff(prompt: previewPrompt)
}
