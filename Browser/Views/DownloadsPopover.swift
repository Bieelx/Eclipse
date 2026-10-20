import SwiftUI
import UniformTypeIdentifiers

/// Recent downloads, newest first. Present it from a toolbar button:
/// `.popover(isPresented: $shown, arrowEdge: .bottom) { DownloadsPopover() }`;
/// badge that button with `Downloads.shared.hasActive`.
struct DownloadsPopover: View {
    /// Inside the library hub: fills the pane instead of sizing itself like a popover.
    var embedded = false
    private var downloads: Downloads { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Downloads").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Clear") { withAnimation(.snappy(duration: 0.2)) { downloads.clear() } }
                    .controlSize(.small)
                    .disabled(!downloads.items.contains { $0.state != .running })
                    .help("Remove finished downloads from the list; files stay on disk")
            }
            .padding(.horizontal, 8)

            if downloads.items.isEmpty {
                Text("No downloads yet")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 64, maxHeight: embedded ? .infinity : nil)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(downloads.items.prefix(Downloads.limit)) { DownloadRow(item: $0) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: embedded ? .infinity : 360)
            }
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(width: embedded ? nil : 300)
    }
}

struct DownloadRow: View {
    let item: DownloadItem
    @State private var hovering = false

    var body: some View {
        Button(action: reveal) {
            HStack(spacing: 10) {
                Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.filename).lineLimit(1).truncationMode(.middle)
                    if item.state == .running {
                        if let fraction = item.fraction {
                            ProgressView(value: fraction)
                        } else {
                            ProgressView()
                        }
                    }
                    Text(status)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(item.state == .failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
                .progressViewStyle(.linear)
                .controlSize(.small)
                Spacer(minLength: 0)
                if item.state == .running {
                    rowButton("pause.circle.fill", "Pause Download") { Downloads.shared.pause(item) }
                } else if item.resumeData != nil, item.state == .paused || item.state == .failed {
                    rowButton("arrow.clockwise.circle.fill", "Resume Download") { Downloads.shared.resume(item) }
                }
                if item.state == .running || item.state == .paused {
                    Button { withAnimation(.snappy(duration: 0.2)) { Downloads.shared.cancel(item) } } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Cancel Download")
                    .accessibilityLabel("Cancel Download")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.rect(cornerRadius: 10))
            .background(.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Show in Finder")
    }

    private func rowButton(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// "12 MB of 45 MB · 2.1 MB/s · 15 sec left", "45 MB", "Cancelled", "Failed".
    private var status: String {
        let size = { (bytes: Int64) in bytes.formatted(.byteCount(style: .file)) }
        switch item.state {
        case .running:
            var parts = [item.total.map { String(localized: "\(size(item.received)) of \(size($0))") } ?? size(item.received)]
            if item.speed > 0 { parts.append(String(localized: "\(size(Int64(item.speed)))/s")) }
            if let seconds = item.secondsRemaining {
                let left = Duration.seconds(max(1, seconds.rounded()))
                    .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
                parts.append(String(localized: "\(left) left"))
            }
            return parts.joined(separator: " · ")
        case .finished: return item.total.map(size) ?? ""
        case .failed: return String(localized: "Failed")
        case .cancelled: return String(localized: "Cancelled")
        case .paused:
            let done = item.total.map { String(localized: "\(size(item.received)) of \(size($0))") } ?? size(item.received)
            return String(localized: "Paused · \(done)")
        }
    }

    private var exists: Bool { FileManager.default.fileExists(atPath: item.destination.path) }

    /// The real file's icon once it exists, otherwise its type's generic icon.
    private var icon: NSImage {
        if item.state == .finished, exists { return NSWorkspace.shared.icon(forFile: item.destination.path) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: item.destination.pathExtension) ?? .data)
    }

    /// Selects the file in Finder, or opens its folder if it is gone or not written yet.
    private func reveal() {
        if exists {
            NSWorkspace.shared.activateFileViewerSelecting([item.destination])
        } else {
            NSWorkspace.shared.open(item.destination.deletingLastPathComponent())
        }
    }
}
