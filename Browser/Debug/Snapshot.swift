#if DEBUG
import AppKit

/// Debug aid: `BROWSER_SNAPSHOT=/path/shot.png` writes the window's own rendering after launch,
/// so UI work can be reviewed without screen-recording permission.
enum Snapshot {
    static func scheduleIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["BROWSER_SNAPSHOT"] else { return }
        let delay = Double(ProcessInfo.processInfo.environment["BROWSER_SNAPSHOT_DELAY"] ?? "") ?? 4
        if let swipe = ProcessInfo.processInfo.environment["BROWSER_SWIPE"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay - 1.2) {
                postSwipe(dx: swipe, end: ProcessInfo.processInfo.environment["BROWSER_SWIPE_END"] != "0")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard let view = NSApp.windows.first(where: \.isVisible)?.contentView?.superview,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            // Window chrome geometry next to the PNG, for checking alignment numerically.
            if let window = NSApp.windows.first(where: \.isVisible),
               let close = window.standardWindowButton(.closeButton), let zoom = window.standardWindowButton(.zoomButton) {
                var info = "close=\(close.convert(close.bounds, to: nil)) zoom=\(zoom.convert(zoom.bounds, to: nil)) window=\(window.frame.size)"
                // Which view would receive a click at these window points (top-left coords)?
                let frame = window.contentView!.superview!
                for p in (ProcessInfo.processInfo.environment["BROWSER_HITTEST"] ?? "").split(separator: ";") {
                    let xy = p.split(separator: ",").compactMap { Double($0) }
                    guard xy.count == 2 else { continue }
                    let hit = frame.hitTest(NSPoint(x: xy[0], y: frame.bounds.height - xy[1]))
                    info += "\nhit \(p): \(hit.map { String(describing: type(of: $0)) } ?? "nil")"
                }
                try? info.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
            }
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
            exit(0)
        }
    }

    /// Feeds a synthetic two-finger trackpad swipe through the app's event queue at mid-sidebar.
    private static func postSwipe(dx: Double, end: Bool) {
        guard let window = NSApp.windows.first(where: \.isVisible) else { return }
        // Synthetic events carry no window, so their location is in screen space; park the window
        // at the screen origin to make the two coincide.
        window.setFrameOrigin(NSScreen.screens[0].frame.origin)
        let point = CGPoint(x: 120, y: NSScreen.screens[0].frame.height - window.frame.height / 2)
        let steps = 12
        var phases: [Int64] = [1] + Array(repeating: 2, count: steps)
        if end { phases.append(4) }
        for (i, phase) in phases.enumerated() {
            let step = phase == 2 ? Int32(dx / Double(steps)) : 0
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                   wheel1: 0, wheel2: step, wheel3: 0) else { continue }
            cg.location = point
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.016) {
                if let event = NSEvent(cgEvent: cg) { NSApp.postEvent(event, atStart: false) }
            }
        }
    }
}
#endif
