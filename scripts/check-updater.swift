import AppKit
import Sparkle

/// Probe a signed test feed with a disposable host bundle. Never installs updates.
@MainActor final class UpdateProbe: NSObject, SPUUpdaterDelegate {
    let url: String
    var done = false
    var found: String?
    var failure: Error?
    init(url: String) { self.url = url }
    func feedURLString(for updater: SPUUpdater) -> String? { url }
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) { found = item.versionString }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) { failure = error; done = true }
    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        failure = error; done = true
    }
}

@main struct UpdateProbeCheck {
    @MainActor static func main() throws {
        let host = Bundle(path: CommandLine.arguments[1])!
        let probe = UpdateProbe(url: CommandLine.arguments[2])
        let expected = CommandLine.arguments[3]
        NSApplication.shared.setActivationPolicy(.prohibited)
        let driver = SPUStandardUserDriver(hostBundle: host, delegate: nil)
        let updater = SPUUpdater(hostBundle: host, applicationBundle: host, userDriver: driver, delegate: probe)
        try updater.start()
        updater.checkForUpdateInformation()
        let deadline = Date().addingTimeInterval(20)
        while !probe.done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if expected == "reject" {
            guard probe.done, probe.failure != nil, probe.found == nil else { fatalError("Sparkle accepted an altered signed feed") }
            print("PASS: Sparkle rejected altered signed feed")
            return
        }
        guard probe.done, probe.failure == nil, probe.found == expected else {
            fatalError("Update probe failed: found=\(probe.found ?? "none"), error=\(String(describing: probe.failure))")
        }
        print("PASS: Sparkle validated signed feed and found build \(expected); no installation performed")
    }
}
