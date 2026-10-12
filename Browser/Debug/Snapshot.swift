#if DEBUG
import AppKit

/// Debug aid: `BROWSER_SNAPSHOT=/path/shot.png` writes the window's own rendering after launch,
/// so UI work can be reviewed without screen-recording permission.
enum Snapshot {
    static func scheduleIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["BROWSER_SNAPSHOT"] else { return }
        let delay = Double(ProcessInfo.processInfo.environment["BROWSER_SNAPSHOT_DELAY"] ?? "") ?? 4
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let view = NSApp.windows.first(where: \.isVisible)?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            exit(0)
        }
    }
}
#endif
