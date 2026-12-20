import Combine
import Sparkle
import SwiftUI

@MainActor @Observable
final class Updates {
    private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    private(set) var canCheckForUpdates = false
    private var automatic = false
    private var downloads = false

    var isConfigured: Bool { controller != nil }
    var automaticallyChecksForUpdates: Bool {
        get { automatic }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloadsUpdates: Bool {
        get { downloads }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    init() {
        guard UpdateConfiguration.isConfigured(Bundle.main.infoDictionary) else {
            controller = nil
            return
        }

        let standard = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil
        )
        controller = standard
        let updater = standard.updater
        // Sparkle owns the user's preferences, including changes from its consent dialog.
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .sink { [weak self] in self?.automatic = $0 }
            .store(in: &subscriptions)
        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .sink { [weak self] in self?.downloads = $0 }
            .store(in: &subscriptions)
        updater.publisher(for: \.canCheckForUpdates)
            .combineLatest(updater.publisher(for: \.sessionInProgress))
            .sink { [weak self] allowed, busy in self?.canCheckForUpdates = allowed && !busy }
            .store(in: &subscriptions)
    }

    func checkForUpdates() {
        guard let updater = controller?.updater,
              updater.canCheckForUpdates, !updater.sessionInProgress else { return }
        updater.checkForUpdates()
    }
}

struct UpdateCommands: Commands {
    let updates: Updates

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…", action: updates.checkForUpdates)
                .disabled(!updates.canCheckForUpdates)
            Toggle("Automatically Check for Updates", isOn: Binding(
                get: { updates.automaticallyChecksForUpdates },
                set: { updates.automaticallyChecksForUpdates = $0 }
            ))
            .disabled(!updates.isConfigured)
            Toggle("Download and Install Updates Automatically", isOn: Binding(
                get: { updates.automaticallyDownloadsUpdates },
                set: { updates.automaticallyDownloadsUpdates = $0 }
            ))
            .disabled(!updates.isConfigured || !updates.automaticallyChecksForUpdates)
        }
    }
}
