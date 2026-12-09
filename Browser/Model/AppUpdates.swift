import Combine
import Sparkle
import SwiftUI

/// Sparkle owns update preferences and signature validation. No custom installer or downloaded code runner.
@MainActor final class AppUpdates: ObservableObject {
    static let shared = AppUpdates()
    @Published private(set) var canCheck = false
    @Published private(set) var automaticallyChecks = false
    @Published private(set) var automaticallyDownloads = false
    private let controller: SPUStandardUpdaterController
    private var started = false

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    }

    func start() {
        guard !started, !SecureStorage.isTestRun else { return }
        controller.startUpdater()
        started = true
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automaticallyChecks)
        controller.updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$automaticallyDownloads)
    }

    func setChecks(_ value: Bool) { controller.updater.automaticallyChecksForUpdates = value }
    func setDownloads(_ value: Bool) { controller.updater.automaticallyDownloadsUpdates = value }

    func check() { if canCheck { controller.checkForUpdates(nil) } }
}

struct UpdateSettingsSection: View {
    @ObservedObject private var updates = AppUpdates.shared
    var body: some View {
        Section("Updates") {
            Toggle("Automatically check for updates", isOn: Binding(get: { updates.automaticallyChecks }, set: updates.setChecks))
            Toggle("Automatically download updates", isOn: Binding(get: { updates.automaticallyDownloads }, set: updates.setDownloads))
                .disabled(!updates.automaticallyChecks)
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
        }
    }
}

struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = AppUpdates.shared
    var body: some View {
        Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
    }
}
