import Foundation
import Observation
import WebKit

/// "Remove elements": click parts of a page to hide them, remembered per host. Hidden elements come
/// back as a stylesheet injected at document start, from an isolated script world the page can't see.
@Observable
final class ElementZapper: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = ElementZapper()

    /// The tab currently in picking mode, and what clicks do there.
    private(set) var zappingTabID: UUID?
    private(set) var zappingMode = PickMode.hide

    enum PickMode: String { case hide, seeThrough, solid }
    /// host → CSS selectors hidden on it.
    private(set) var rules: [String: [String]]
    /// host → custom look (CSS, see-through background, forced dark), like Arc's Boosts.
    private(set) var styles: [String: SiteStyle]

    @ObservationIgnored private weak var zappingWebView: WKWebView?
    @ObservationIgnored private let world = WKContentWorld.world(name: "eclipse-zap")

    private static var file: URL { SessionFile.url.deletingLastPathComponent().appending(path: "RemovedElements.bin") }
    private static var stylesFile: URL { SessionFile.url.deletingLastPathComponent().appending(path: "SiteStyles.bin") }

    private override init() {
        rules = SecureStorage.read(Self.file).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
        styles = SecureStorage.read(Self.stylesFile).flatMap { try? JSONDecoder().decode([String: SiteStyle].self, from: $0) } ?? [:]
        super.init()
    }

    /// The host comes from WebKit's record of the asking frame, not from anything the page says.
    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let host = message.frameInfo.securityOrigin.host.lowercased()
        let style = styles[host] ?? SiteStyle()
        let seeThrough = isSeeThrough(host)
        // A ready-made theme replaces the guessing scan; it knows the site's own layers.
        let theme = seeThrough ? SiteThemes.css(for: host, overrides: style.themeFeatures) : ""
        return (["selectors": rules[host] ?? [], "css": style.css, "transparent": seeThrough, "dark": style.dark,
                 "clear": style.clear, "glass": style.glass, "solid": style.solid, "theme": theme], nil)
    }

    func count(for host: String) -> Int { rules[host]?.count ?? 0 }

    // MARK: Picking

    func toggle(_ tab: BrowserTab, mode: PickMode = .hide, store: BrowserStore? = nil) {
        if zappingTabID == tab.id, zappingMode == mode { stop() } else { Task { await start(tab, mode: mode, store: store) } }
    }

    /// Each click hides (or makes see-through) one element and saves it; Escape, the menu item or
    /// navigating away ends it.
    func start(_ tab: BrowserTab, mode: PickMode = .hide, store: BrowserStore? = nil) async {
        guard let webView = tab.webView, let host = SitePermissions.host(of: webView.url) else { return }
        stop()
        // Clearing a part only shows the window if the page itself is see-through too.
        if mode == .seeThrough, !isSeeThrough(host), let store {
            setSeeThrough(true, for: host, store: store)
            try? await Task.sleep(for: .seconds(1)) // let the reload land before picking
        }
        zappingTabID = tab.id
        zappingMode = mode
        zappingWebView = webView
        webView.window?.makeFirstResponder(webView) // so Escape reaches the page
        let hint: String
        switch mode {
        case .hide: hint = String(localized: "Click elements to remove them · Esc to finish")
        case .seeThrough: hint = String(localized: "Click parts to make them see-through · Esc to finish")
        case .solid: hint = String(localized: "Click parts to restore their background · Esc to finish")
        }
        while zappingTabID == tab.id,
              let picked = try? await webView.callAsyncJavaScript(Self.picker, arguments: ["hint": hint, "mode": mode.rawValue],
                                                                  in: nil, contentWorld: world) as? [String: Any],
              let selector = picked["selector"] as? String {
            if mode == .hide {
                var list = rules[host] ?? []
                if !list.contains(selector) { list.append(selector) }
                rules[host] = list
                save()
            } else {
                var style = style(for: host)
                style.clear.removeAll { $0 == selector }
                style.glass.removeAll { $0 == selector }
                style.solid.removeAll { $0 == selector }
                if mode == .solid {
                    style.solid.append(selector)
                } else if picked["glass"] as? Bool == true {
                    if !style.glass.contains(selector) { style.glass.append(selector) }
                } else if !style.clear.contains(selector) {
                    style.clear.append(selector)
                }
                saveStyle(style, for: host) // no reload: the page already shows it
            }
        }
        if zappingTabID == tab.id { zappingTabID = nil }
    }

    func seeThroughCount(for host: String) -> Int { style(for: host).clear.count + style(for: host).glass.count }

    /// Puts back the backgrounds of every part picked on `host`.
    func restoreSeeThrough(host: String, store: BrowserStore) {
        var style = style(for: host)
        style.clear = []
        style.glass = []
        setStyle(style, for: host, store: store)
    }

    func restoreSolid(host: String, store: BrowserStore) {
        var style = style(for: host)
        style.solid = []
        setStyle(style, for: host, store: store)
    }

    func stop() {
        guard zappingTabID != nil else { return }
        zappingTabID = nil
        zappingWebView?.evaluateJavaScript("window.__eclipseZap?.(null)", in: nil, in: world, completionHandler: nil)
    }

    /// Shows everything removed on `host` again.
    func restore(host: String, store: BrowserStore) {
        guard rules.removeValue(forKey: host) != nil else { return }
        save()
        store.webViews(host: host).forEach { $0.reload() }
    }

    // MARK: Site styles

    func style(for host: String) -> SiteStyle { styles[host] ?? SiteStyle() }

    /// See-through by the site's own switch, or by Settings › Appearance for sites with a ready-made theme.
    func isSeeThrough(_ host: String) -> Bool {
        let style = style(for: host)
        return style.transparent || (BrowserSettings.autoSiteThemes && !style.optOut && SiteThemes.hasTheme(host))
    }

    func setSeeThrough(_ on: Bool, for host: String, store: BrowserStore) {
        var style = style(for: host)
        style.transparent = on
        style.optOut = !on && SiteThemes.hasTheme(host)
        setStyle(style, for: host, store: store)
    }

    func setThemeFeature(_ id: String, on: Bool, for host: String, store: BrowserStore) {
        var style = style(for: host)
        style.themeFeatures[id] = on
        setStyle(style, for: host, store: store)
    }

    /// Stores the look and reloads the host's pages so it applies from the first paint.
    func setStyle(_ style: SiteStyle, for host: String, store: BrowserStore) {
        saveStyle(style, for: host)
        store.webViews(host: host).forEach { $0.reload() }
    }

    private func saveStyle(_ style: SiteStyle, for host: String) {
        styles[host] = style.isEmpty ? nil : style
        do { try SecureStorage.write(try JSONEncoder().encode(styles), to: Self.stylesFile) }
        catch { NSLog("%@", "Saving site styles failed: \(error)") }
    }

    /// A see-through page needs its web view to stop painting the default white behind it.
    /// `drawsBackground` is private WebKit API (like PiP's); guarded so a missing key is a no-op.
    func applyBackground(to webView: WKWebView) {
        let transparent = SitePermissions.host(of: webView.url).map(isSeeThrough) ?? false
        guard webView.responds(to: NSSelectorFromString("_setDrawsBackground:")) ||
              webView.responds(to: NSSelectorFromString("setDrawsBackground:")) else { return }
        if (webView.value(forKey: "drawsBackground") as? Bool) == transparent {
            webView.setValue(!transparent, forKey: "drawsBackground")
        }
    }

    // MARK: Injection

    /// Once per Space: at document start every page asks for its host's rules over a message
    /// handler that only the isolated world can reach, so changes apply on the next load.
    func install(on controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: world, name: "eclipseZap")
        controller.addUserScript(WKUserScript(source: Self.seeThrough + Self.applier, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: world))
    }

    private func save() {
        do { try SecureStorage.write(try JSONEncoder().encode(rules), to: Self.file) }
        catch { NSLog("%@", "Saving removed elements failed: \(error)") }
    }

    /// One rule per selector, so a selector WebKit rejects can't void the others. Custom CSS goes
    /// in its own <style> as typed. Transparent only clears the page's own root backgrounds, so
    /// inner panels keep theirs and the page still works (unlike making every element see-through).
    private static let applier = """
        window.webkit.messageHandlers.eclipseZap.postMessage(null).then(r => {
          if (!r) return;
          const add = text => {
            const style = document.createElement('style');
            style.dataset.eclipse = '';
            if (text) style.textContent = text;
            document.documentElement.appendChild(style);
            return style;
          };
          if (r.selectors.length) {
            const style = add('');
            for (const selector of r.selectors) {
              try { style.sheet.insertRule(selector + '{display:none !important}', style.sheet.cssRules.length); } catch {}
            }
          }
          if (r.transparent) seeThrough(r, text => {
            const style = add(text);
            style.dataset.eclipseTransparency = '';
            return style;
          });
          if (r.dark) add('html { filter: invert(1) hue-rotate(180deg) !important; background: #fff !important; }' +
                          'img, video, picture, canvas, iframe, embed, object, [style*="background-image"] { filter: invert(1) hue-rotate(180deg) !important; }');
          if (r.css) add(r.css);
        });
        """

    /// See-through pages: the root backgrounds go, then the large opaque layers sites paint over
    /// them (YouTube's app shell, full-page wrappers) are cleared, and full-width bars stuck to the
    /// top (search headers that turn solid on scroll) become frosted glass so text under them stays
    /// readable. Re-checked on scroll and every few seconds for single-page apps; parts picked by
    /// hand are plain rules.
    private static let seeThrough = """
        const seeThrough = (r, add) => {
          const clearCSS = 'background: transparent !important; background-color: transparent !important; background-image: none !important;';
          const glassCSS = 'background: rgba(18, 18, 22, .38) !important; background-image: none !important;' +
            '-webkit-backdrop-filter: blur(24px) saturate(1.5) !important; backdrop-filter: blur(24px) saturate(1.5) !important;';
          add(`html, body { ${clearCSS} } [data-eclipse-see="clear"] { ${clearCSS} } [data-eclipse-see="glass"] { ${glassCSS} }` +
              ':root { --yt-spec-base-background: transparent !important; --yt-frosted-glass-desktop: transparent !important; }');
          if (r.theme) add(r.theme);
          const style = add('');
          for (const selector of r.clear) { try { style.sheet.insertRule(selector + '{' + clearCSS + '}', style.sheet.cssRules.length); } catch {} }
          for (const selector of r.glass) { try { style.sheet.insertRule(selector + '{' + glassCSS + '}', style.sheet.cssRules.length); } catch {} }
          // Read the site's own backgrounds with only our transparency sheets disabled. Inline
          // overrides win over theme selectors; reload restores them when an exception is removed.
          const solidElements = new WeakSet();
          const originalInline = new WeakMap();
          const properties = ['background-color', 'background-image', 'backdrop-filter', '-webkit-backdrop-filter'];
          window.__eclipseClear = (selector, el) => {
            r.solid = r.solid.filter(value => value !== selector);
            for (const [name, value, priority] of originalInline.get(el) || []) {
              if (value) el.style.setProperty(name, value, priority); else el.style.removeProperty(name);
            }
            solidElements.delete(el);
            originalInline.delete(el);
          };
          const restoreSolid = () => {
            const targets = [];
            for (const selector of r.solid) {
              try { targets.push(...document.querySelectorAll(selector)); } catch {}
            }
            const fresh = [...new Set(targets)].filter(el => !solidElements.has(el));
            if (!fresh.length) return;
            const sheets = [...document.querySelectorAll('style[data-eclipse-transparency]')].map(el => el.sheet).filter(Boolean);
            const disabled = sheets.map(sheet => sheet.disabled);
            sheets.forEach(sheet => { sheet.disabled = true; });
            const backgrounds = fresh.map(el => {
              const own = getComputedStyle(el);
              const image = own.backgroundImage;
              let color = own.backgroundColor;
              for (let n = el; n; n = n.parentElement) {
                const candidate = getComputedStyle(n).backgroundColor;
                if (candidate !== 'transparent' && candidate !== 'rgba(0, 0, 0, 0)') { color = candidate; break; }
              }
              if (color === 'transparent' || color === 'rgba(0, 0, 0, 0)') color = 'Canvas';
              return { color, image };
            });
            sheets.forEach((sheet, index) => { sheet.disabled = disabled[index]; });
            fresh.forEach((el, index) => {
              originalInline.set(el, properties.map(name => [name, el.style.getPropertyValue(name), el.style.getPropertyPriority(name)]));
              el.style.setProperty('background-color', backgrounds[index].color, 'important');
              el.style.setProperty('background-image', backgrounds[index].image, 'important');
              el.style.setProperty('backdrop-filter', 'none', 'important');
              el.style.setProperty('-webkit-backdrop-filter', 'none', 'important');
              delete el.dataset.eclipseSee;
              solidElements.add(el);
            });
          };
          window.__eclipseSolid = selector => {
            if (!r.solid.includes(selector)) r.solid.push(selector);
            restoreSolid();
          };
          const opaque = el => {
            const m = getComputedStyle(el).backgroundColor.match(/rgba?\\(([^)]+)\\)/);
            if (!m) return false;
            const parts = m[1].split(/[ ,\\/]+/).filter(Boolean).map(Number);
            return parts.length < 4 || parts[3] > 0.05;
          };
          const scan = () => {
            restoreSolid();
            if (r.theme) return;
            const W = innerWidth, H = innerHeight;
            const points = [[W / 2, 8], [W / 2, 60], [W / 2, H / 2], [W / 2, H * 0.85], [W * 0.15, H / 2], [W * 0.85, H / 2]];
            for (const [x, y] of points) {
              for (let el = document.elementFromPoint(x, y); el && el !== document.documentElement && el !== document.body; el = el.parentElement) {
                if (el.dataset.eclipseSee || solidElements.has(el)) continue;
                const box = el.getBoundingClientRect();
                if (box.width < W * 0.8) continue;
                // A bar at the very top (the stuck header itself or the panel inside it that paints).
                if (box.top <= 1 && box.bottom > 0 && box.height < H * 0.3) {
                  if (opaque(el)) el.dataset.eclipseSee = 'glass';
                } else if (box.height >= H * 0.5 && opaque(el)) {
                  el.dataset.eclipseSee = 'clear';
                }
              }
            }
          };
          let queued = false;
          const later = () => { if (!queued) { queued = true; setTimeout(() => { queued = false; scan(); }, 120); } };
          scan();
          addEventListener('DOMContentLoaded', scan);
          addEventListener('load', scan);
          addEventListener('scroll', later, { passive: true, capture: true });
          setInterval(scan, 2000);
        };
        """

    /// Resolves with {selector, glass} for the clicked element, or null when picking ends. In
    /// see-through mode the pick is the nearest ancestor that actually paints a background.
    private static let picker = """
        return await new Promise(resolve => {
          window.__eclipseZap?.(null);
          const selector = el => {
            const parts = [];
            for (let n = el; n && n !== document.documentElement; n = n.parentElement) {
              if (n.id && !/\\d{4,}/.test(n.id)) {
                const id = '#' + CSS.escape(n.id);
                if (document.querySelectorAll(id).length === 1) { parts.unshift(id); break; }
              }
              let part = CSS.escape(n.localName);
              const same = n.parentElement ? [...n.parentElement.children].filter(c => c.localName === n.localName) : [];
              if (same.length > 1) part += `:nth-of-type(${same.indexOf(n) + 1})`;
              parts.unshift(part);
            }
            return parts.join(' > ');
          };
          const see = mode === 'seeThrough';
          const painted = el => {
            for (let n = el; n && n !== document.documentElement && n !== document.body; n = n.parentElement) {
              const m = getComputedStyle(n).backgroundColor.match(/rgba?\\(([^)]+)\\)/);
              const parts = m ? m[1].split(/[ ,\\/]+/).filter(Boolean).map(Number) : [];
              if ((m && (parts.length < 4 || parts[3] > 0.05)) || getComputedStyle(n).backgroundImage !== 'none') return n;
            }
            return null;
          };
          const color = see ? '10,132,255' : '255,69,58';
          const box = document.createElement('div');
          box.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;display:none;' +
            `background:rgba(${color},.16);outline:2px solid rgb(${color});border-radius:4px`;
          const tip = document.createElement('div');
          tip.textContent = hint;
          tip.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;left:50%;top:12px;' +
            'transform:translateX(-50%);padding:7px 14px;border-radius:999px;background:rgba(28,28,30,.88);' +
            'color:#fff;font:500 12px -apple-system,system-ui,sans-serif;box-shadow:0 4px 16px rgba(0,0,0,.25)';
          document.documentElement.append(box, tip);
          let target = null;
          const move = e => {
            const el = e.target;
            target = el instanceof Element && el !== document.documentElement && el !== document.body ? el : null;
            if (target && see) target = painted(target);
            if (!target) { box.style.display = 'none'; return; }
            const r = target.getBoundingClientRect();
            Object.assign(box.style, { display: 'block', left: r.left + 'px', top: r.top + 'px',
                                       width: r.width + 'px', height: r.height + 'px' });
          };
          const block = e => { e.preventDefault(); e.stopImmediatePropagation(); };
          const click = e => {
            block(e);
            if (!target) return;
            const result = { selector: selector(target), glass: false };
            if (mode === 'solid') {
              window.__eclipseSolid?.(result.selector);
            } else if (see) {
              window.__eclipseClear?.(result.selector, target);
              const position = getComputedStyle(target).position;
              result.glass = position === 'fixed' || position === 'sticky';
              target.dataset.eclipseSee = result.glass ? 'glass' : 'clear';
            } else {
              target.style.setProperty('display', 'none', 'important');
            }
            done(result);
          };
          const key = e => { if (e.key === 'Escape') { block(e); done(null); } };
          const events = [['mouseover', move], ['mousemove', move], ['click', click], ['mousedown', block],
                          ['mouseup', block], ['pointerdown', block], ['pointerup', block], ['auxclick', block],
                          ['contextmenu', block], ['keydown', key]];
          for (const [type, f] of events) window.addEventListener(type, f, true);
          function done(value) {
            for (const [type, f] of events) window.removeEventListener(type, f, true);
            box.remove(); tip.remove();
            window.__eclipseZap = null;
            resolve(value);
          }
          window.__eclipseZap = done;
        });
        """
}

nonisolated struct SiteStyle: Codable, Equatable, Sendable {
    var css = ""
    var transparent = false
    var dark = false
    /// Parts picked to lose their background, and sticky bars picked to become frosted glass.
    var clear: [String] = []
    var glass: [String] = []
    /// Exceptions to automatic transparency, applied after the site theme.
    var solid: [String] = []
    /// Ready-made theme features switched away from their default.
    var themeFeatures: [String: Bool] = [:]
    /// Turned off here although Settings makes themed sites see-through.
    var optOut = false
    var isEmpty: Bool {
        css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !transparent && !dark && clear.isEmpty && glass.isEmpty
            && solid.isEmpty && themeFeatures.isEmpty && !optOut
    }

    init() {}

    // Files written before picked parts existed lack those keys.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        css = try c.decodeIfPresent(String.self, forKey: .css) ?? ""
        transparent = try c.decodeIfPresent(Bool.self, forKey: .transparent) ?? false
        dark = try c.decodeIfPresent(Bool.self, forKey: .dark) ?? false
        clear = try c.decodeIfPresent([String].self, forKey: .clear) ?? []
        glass = try c.decodeIfPresent([String].self, forKey: .glass) ?? []
        solid = try c.decodeIfPresent([String].self, forKey: .solid) ?? []
        themeFeatures = try c.decodeIfPresent([String: Bool].self, forKey: .themeFeatures) ?? [:]
        optOut = try c.decodeIfPresent(Bool.self, forKey: .optOut) ?? false
    }
}
