import SwiftUI
import UniformTypeIdentifiers

/// Recent downloads, newest first. Present it from a toolbar button:
/// `.popover(isPresented: $shown, arrowEdge: .bottom) { DownloadsPopover() }`;
/// badge that button with `Downloads.shared.hasActive`.
struct DownloadsPopover: View {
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
                    .frame(maxWidth: .infinity, minHeight: 64)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(downloads.items.prefix(Downloads.limit)) { DownloadRow(item: $0) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 360)
            }
        }
        .font(.system(size: 13))
        .padding(14)
        .frame(width: 300)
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
                    switch item.state {
                    case .running:
                        if let fraction = item.fraction {
                            ProgressView(value: fraction)
                        } else {
                            ProgressView()
                        }
                    case .finished:
                        EmptyView()
                    case .failed:
                        Text("Failed").font(.system(size: 11)).foregroundStyle(.red)
                    }
                }
                .progressViewStyle(.linear)
                .controlSize(.small)
                Spacer(minLength: 0)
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
