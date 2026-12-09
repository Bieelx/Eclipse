#if DEBUG
import AppKit

@MainActor enum TransferCheck {
    static func run(report: String) {
        guard SecureStorage.isTestRun, let store = PopOutPlayer.debugStore else { return }
        do {
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            clipboard.setString("synthetic first", forType: .string)
            let expectedVersion = clipboard.changeCount
            clipboard.clearContents(); clipboard.setString("synthetic newer", forType: .string)
            do { try TransferClipboard.copy("transfer", to: clipboard, expectedChangeCount: expectedVersion); throw CheckFailure.failed("clipboard overwritten") }
            catch ProfileTransfer.Failure.clipboardChanged { }
            guard clipboard.string(forType: .string) == "synthetic newer" else { throw CheckFailure.failed("clipboard changed") }
            try TransferClipboard.copy("transfer", to: clipboard, expectedChangeCount: clipboard.changeCount)
            guard clipboard.string(forType: .string) == "transfer", clipboard.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) == true else { throw CheckFailure.failed("clipboard metadata missing") }
            let previousDefaults = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            UserDefaults.standard.setVolatileDomain([BrowserSettings.clearDataOnQuitKey: true], forName: UserDefaults.argumentDomain)
            guard AppDelegate().applicationShouldTerminate(NSApp) == .terminateNow else { throw CheckFailure.failed("test exit entered cleanup") }
            UserDefaults.standard.setVolatileDomain(previousDefaults, forName: UserDefaults.argumentDomain)
            let credential = Credential(host: "example.com", username: "synthetic", password: "incoming")
            let tab = TabState(id: UUID(), url: URL(string: "https://example.com"), title: "Synthetic")
            let space = SpaceState(id: UUID(), name: "Hits", hue: 0.3, pinned: [], tabs: [tab], selectedTabID: tab.id)
            let package = ProfileTransfer.Package(spaces: [space], credentials: [credential])
            if ProcessInfo.processInfo.environment["BROWSER_TRANSFER_LOCKED"] == "1" {
                let url = SessionFile.url.deletingLastPathComponent().appending(path: "Passwords.bin")
                let before = try Data(contentsOf: url)
                guard !Passwords.shared.canTransfer else { throw CheckFailure.failed("corrupt vault was readable") }
                do { _ = try store.checkTransfer(package); throw CheckFailure.failed("corrupt vault allowed import") }
                catch is ProfileTransfer.Failure { }
                guard try Data(contentsOf: url) == before else { throw CheckFailure.failed("corrupt vault was overwritten") }
            } else {
                let initial = SessionSnapshot(store)
                guard try store.checkTransfer(package) == 0 else { throw CheckFailure.failed("unexpected preview conflict") }
                let local = Credential(host: credential.host, username: credential.username, password: "keep-local")
                Passwords.shared.add(local)
                let count = try store.importTransfer(package)
                guard count == 1, Passwords.shared.credentials.first(where: { $0.id == local.id })?.password == "keep-local",
                      store.spaces.count == initial.spaces.count + 1,
                      store.activeSpaceID == initial.activeSpaceID else { throw CheckFailure.failed("destination state changed") }
                let imported = store.spaces.last!
                guard imported.id != space.id, imported.tabs.first?.id == imported.selectedTabID,
                      imported.tabs.first?.isLoaded == false else { throw CheckFailure.failed("remapping or lazy restore failed") }
                let saved = SessionFile.load()
                guard saved == SessionSnapshot(store) else { throw CheckFailure.failed("session not durable") }
                let vaultURL = SessionFile.url.deletingLastPathComponent().appending(path: "Passwords.bin")
                let vault = try JSONSerialization.jsonObject(with: SecureStorage.readRequired(vaultURL)) as! [String: Any]
                guard (vault["credentials"] as? [[String: Any]])?.first?["password"] as? String == "keep-local" else {
                    throw CheckFailure.failed("vault not durable")
                }
                do { _ = try store.importTransfer(package); throw CheckFailure.failed("repeat import succeeded") }
                catch ProfileTransfer.Failure.repeated { }
                guard store.spaces.count == initial.spaces.count + 1 else { throw CheckFailure.failed("repeat duplicated spaces") }
                let bytesBefore = try Data(contentsOf: vaultURL)
                try Data("synthetic corruption after preview".utf8).write(to: vaultURL)
                do { _ = try store.checkTransfer(ProfileTransfer.Package(spaces: [space], credentials: [credential])); throw CheckFailure.failed("changed vault allowed import") }
                catch is CheckFailure { throw CheckFailure.failed("changed vault allowed import") }
                catch { }
                guard try Data(contentsOf: vaultURL) == Data("synthetic corruption after preview".utf8) else { throw CheckFailure.failed("changed vault overwritten") }
                try bytesBefore.write(to: vaultURL)
            }
            try "PASS: transfer integration, durable session/vault, repeat protection and locked vault\n".write(toFile: report, atomically: true, encoding: .utf8)
        } catch {
            try? "FAIL: \(error)\n".write(toFile: report, atomically: true, encoding: .utf8)
        }
        NSApp.terminate(nil)
    }
    private enum CheckFailure: Error { case failed(String) }
}
#endif
