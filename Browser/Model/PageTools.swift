import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

/// One-shot page actions: print, PDF, web archive, screenshots, source, share, reader, open file.
enum PageTools {
    static func print(_ tab: BrowserTab?) {
        guard let webView = tab?.webView, let window = webView.window else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let operation = webView.printOperation(with: info)
        // WebKit's print view otherwise comes out blank: it needs a real frame.
        operation.view?.frame = webView.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    static func exportPDF(_ tab: BrowserTab?) {
        guard let tab, let webView = tab.webView else { return }
        Task {
            guard let data = try? await webView.pdf() else { return }
            await save(data, name: fileName(tab, ext: "pdf"), type: .pdf, window: webView.window)
        }
    }

    /// ⌘S: Safari-style .webarchive, the page with its images and styles in one file.
    static func saveWebArchive(_ tab: BrowserTab?) {
        guard let tab, let webView = tab.webView else { return }
        Task {
            let result = await withCheckedContinuation { done in webView.createWebArchiveData { done.resume(returning: $0) } }
            guard let data = try? result.get() else { return }
            await save(data, name: fileName(tab, ext: "webarchive"), type: .webArchive, window: webView.window)
        }
    }

    /// Visible area, or the whole page (rendered from WebKit's single-page PDF). Saved next to the
    /// user's screenshots and copied to the clipboard.
    static func screenshot(_ tab: BrowserTab?, fullPage: Bool) {
        guard let tab, let webView = tab.webView else { return }
        Task {
            let image: NSImage?
            if fullPage {
                image = (try? await webView.pdf()).flatMap(render)
            } else {
                image = try? await webView.takeSnapshot(configuration: nil)
            }
            guard let image, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([image])
            let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
                .replacingOccurrences(of: ":", with: ".")
            let file = Screenshots.folder.appending(path: "Eclipse \(stamp).png")
            try? png.write(to: file, options: .atomic)
            NSSound(named: "Grab")?.play()
        }
    }

    private static func render(_ pdf: Data) -> NSImage? {
        guard let page = PDFDocument(data: pdf)?.page(at: 0) else { return nil }
        let box = page.bounds(for: .mediaBox)
        // 2x for Retina sharpness, capped so a very long page stays a sane size.
        let scale = min(2, 16_000 / max(box.height, 1))
        let size = NSSize(width: box.width * scale, height: box.height * scale)
        return NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.white.setFill()
            rect.fill()
            context.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: context)
            return true
        }
    }

    // MARK: Source

    static func viewSource(_ tab: BrowserTab?) {
        guard let tab, let webView = tab.webView else { return }
        Task {
            let html = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML", in: nil,
                                                              contentWorld: .defaultClient)) as? String ?? ""
            SourceWindow.show(html, title: String(localized: "Source of \(tab.displayTitle)"))
        }
    }

    // MARK: Call diagnostics

    /// Evidence for "I can't see the shared screen" (docs/teams-screen-sharing.md): run it while the
    /// call is failing. Tells a missing video element from a live track that decodes no frames.
    static func copyCallDiagnostics(_ tab: BrowserTab?) {
        guard let tab, let webView = tab.webView else { return }
        let script = """
            JSON.stringify({
              at: new Date().toISOString(), host: location.host, agent: navigator.userAgent,
              visibility: document.visibilityState, focused: document.hasFocus(),
              videos: [...document.querySelectorAll('video')].map(v => ({
                size: v.videoWidth + 'x' + v.videoHeight, shown: v.clientWidth + 'x' + v.clientHeight,
                paused: v.paused, readyState: v.readyState, error: v.error && v.error.message,
                frames: v.getVideoPlaybackQuality ? v.getVideoPlaybackQuality().totalVideoFrames : null,
                dropped: v.getVideoPlaybackQuality ? v.getVideoPlaybackQuality().droppedVideoFrames : null,
                time: v.currentTime,
                tracks: v.srcObject && v.srcObject.getTracks ? v.srcObject.getTracks().map(t => ({
                  kind: t.kind, state: t.readyState, muted: t.muted, enabled: t.enabled, label: t.label,
                  settings: t.getSettings ? t.getSettings() : null })) : null
              }))
            }, null, 2)
            """
        Task {
            let page = (try? await webView.evaluateJavaScript(script, in: nil, contentWorld: .page)) as? String ?? "page did not answer"
            let report = """
                \(page)
                tab: inWindow=\(webView.window != nil) poppedOut=\(tab.isPoppedOut) capturing=\(tab.isCapturing) \
                playing=\(tab.isPlayingMedia) frame=\(Int(webView.frame.width))x\(Int(webView.frame.height))
                """
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
        }
    }

    // MARK: Share

    static func share(_ tab: BrowserTab?) {
        guard let url = tab?.url, let view = tab?.webView ?? NSApp.keyWindow?.contentView else { return }
        let picker = NSSharingServicePicker(items: [url])
        picker.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.maxY - 4, width: 1, height: 1),
                    of: view, preferredEdge: .minY)
    }

    // MARK: Open file

    static func openFile(in store: BrowserStore) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html, .pdf, .image, .svg, .plainText, .webArchive, .xml, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.open(url)
    }

    // MARK: Reader

    /// Toggles a clean reading view drawn over the page (closed shadow root, isolated world): the
    /// main article's text and images in a calm typeface. Escape or ⇧⌘R leaves it.
    static func toggleReader(_ tab: BrowserTab?) {
        tab?.webView?.evaluateJavaScript(readerScript, in: nil, in: .defaultClient) { result in
            if case .failure(let error) = result { NSLog("%@", "Reader failed: \(error)") }
        }
    }

    private static let readerScript = """
        (() => {
          const old = document.getElementById('__eclipse_reader');
          if (old) { old.remove(); document.documentElement.style.overflow = ''; return false; }
          const text = el => [...el.querySelectorAll('p')].reduce((n, p) => n + p.innerText.length, 0);
          let best = document.querySelector('article');
          if (!best || text(best) < 400) {
            let score = 0;
            for (const el of document.querySelectorAll('article, main, section, div')) {
              const own = [...el.children].filter(c => c.tagName === 'P').reduce((n, p) => n + p.innerText.length, 0);
              if (own > score) { score = own; best = el; }
            }
          }
          best = best ?? document.querySelector('main, [role="main"]') ?? document.body;
          if (!best) return false;
          const clone = best.cloneNode(true);
          clone.querySelectorAll('script, style, noscript, iframe, form, button, input, nav, aside, footer, svg, [aria-hidden="true"]').forEach(e => e.remove());
          clone.querySelectorAll('*').forEach(e => {
            for (const a of [...e.attributes]) if (!['src', 'href', 'alt', 'srcset'].includes(a.name)) e.removeAttribute(a.name);
            if (e.tagName === 'IMG' && !e.getAttribute('src')) e.remove();
          });
          const host = document.createElement('div');
          host.id = '__eclipse_reader';
          host.style.cssText = 'position:fixed;inset:0;z-index:2147483647;overflow:auto';
          const root = host.attachShadow({ mode: 'closed' });
          root.innerHTML = `<style>
            :host { all: initial; }
            .page { min-height: 100%; background: #f7f3ea; color: #26231e; font: 20px/1.65 "New York", ui-serif, Georgia, serif; padding: 64px 24px 120px; box-sizing: border-box; }
            article { max-width: 680px; margin: 0 auto; }
            h1 { font: 700 36px/1.2 ui-serif, Georgia, serif; margin: 0 0 8px; }
            .site { font: 500 13px -apple-system, system-ui; color: #8a8273; margin-bottom: 40px; letter-spacing: .02em; text-transform: uppercase; }
            img, video, figure { max-width: 100%; height: auto; border-radius: 8px; }
            a { color: #a0522d; }
            pre, code { font-size: 15px; white-space: pre-wrap; }
            blockquote { border-left: 3px solid #d8cfbd; margin-left: 0; padding-left: 20px; color: #5c554a; }
            .close { position: fixed; top: 16px; right: 20px; font: 500 13px -apple-system, system-ui; background: rgba(0,0,0,.06); border: 0; border-radius: 999px; padding: 6px 12px; cursor: pointer; color: inherit; }
            @media (prefers-color-scheme: dark) {
              .page { background: #1d1c1a; color: #e6e1d6; }
              .site { color: #8f887b; } a { color: #e3a074; } blockquote { border-color: #3d3a35; color: #b5ad9f; }
              .close { background: rgba(255,255,255,.1); }
            }
          </style><div class="page"><button class="close">Esc</button><article><h1></h1><div class="site"></div></article></div>`;
          root.querySelector('h1').textContent = document.title;
          root.querySelector('.site').textContent = location.hostname.replace(/^www\\./, '');
          root.querySelector('article').append(clone);
          const close = () => { host.remove(); document.documentElement.style.overflow = ''; removeEventListener('keydown', key, true); };
          const key = e => { if (e.key === 'Escape') { e.preventDefault(); close(); } };
          root.querySelector('.close').addEventListener('click', close);
          addEventListener('keydown', key, true);
          document.documentElement.append(host);
          document.documentElement.style.overflow = 'hidden';
          return true;
        })()
        """

    // MARK: Helpers

    private static func fileName(_ tab: BrowserTab, ext: String) -> String {
        let base = Downloads.safeFilename(tab.displayTitle)
        return "\(base.prefix(80)).\(ext)"
    }

    private static func save(_ data: Data, name: String, type: UTType, window: NSWindow?) async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.directoryURL = BrowserSettings.downloadFolder
        let response = if let window { await panel.beginSheetModal(for: window) } else { panel.runModal() }
        guard response == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
}

/// Read-only, searchable page source in a plain window (⌘F works through the text view's find bar).
enum SourceWindow {
    private static var windows: [NSWindow] = []

    static func show(_ text: String, title: String) {
        let scroll = NSTextView.scrollableTextView()
        let textView = scroll.documentView as! NSTextView
        textView.isEditable = false
        textView.isRichText = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.string = text
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = title
        window.contentView = scroll
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
        windows.removeAll { !$0.isVisible && $0 !== window }
    }
}
