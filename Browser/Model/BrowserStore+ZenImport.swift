import AppKit

extension BrowserStore {
    /// File > Import from Zen…: appends new Spaces; existing Spaces are never replaced or merged.
    func importFromZen() {
        guard let profile = ZenImport.activeProfile() ?? pickZenProfile() else { return }
        let zenRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "app.zen-browser.zen").isEmpty
        Task {
            do {
                let result = try await Task.detached { try ZenImport.load(profile: profile) }.value
                // Tabs arrive without web views; each loads the first time it is shown.
                spaces.append(contentsOf: result.spaces.map { Space(state: $0, isPrivate: isPrivate) })
                showZenSummary(result.summary, zenRunning: zenRunning)
            } catch {
                let alert = NSAlert()
                alert.messageText = String(localized: "Couldn’t import from Zen")
                alert.informativeText = error as? ZenImport.Failure == .noSession
                    ? String(localized: "No Zen session was found in that folder. Choose a folder inside Zen’s Profiles.")
                    : String(localized: "The Zen session file could not be read.")
                alert.runModal()
            }
        }
    }

    private func pickZenProfile() -> URL? {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose your Zen profile folder")
        panel.prompt = String(localized: "Import")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = ZenImport.root.appending(path: "Profiles", directoryHint: .isDirectory)
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func showZenSummary(_ s: ZenImport.Summary, zenRunning: Bool) {
        let alert = NSAlert()
        alert.messageText = s.spaces == 0 ? String(localized: "Nothing to import from Zen") : String(localized: "Imported from Zen")
        var lines = [String(localized: "\(s.spaces) Spaces, \(s.essentials) Essentials, \(s.pinned) pinned tabs, \(s.folders) folders, \(s.tabs) open tabs."),
                     String(localized: "\(s.skipped) skipped (empty, preview or internal pages).")]
        if s.essentials > 0 { lines.append(String(localized: "Global Essentials are copied into every new Space.")) }
        if zenRunning { lines.append(String(localized: "Zen is running, so this is its latest autosave.")) }
        lines.append(String(localized: "Passwords, cookies, history and extensions are not imported."))
        alert.informativeText = lines.joined(separator: "\n")
        alert.runModal()
    }
}
