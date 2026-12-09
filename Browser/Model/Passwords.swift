import AppKit
import CryptoKit
import LocalAuthentication
import Observation
import WebKit


/// Eclipse's own password manager. Apple Passwords has no public API for other browsers, so logins
/// live here instead: encrypted with the same keychain key as the rest of the data, offered in a
/// small menu under login fields (one click fills), saved after a sign-in on approval, and importable
/// from the CSV that Passwords, Safari, Chrome and Firefox export (two-factor codes included).
@Observable
final class Passwords: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = Passwords()

    private(set) var credentials: [Credential]
    private(set) var canTransfer: Bool
    /// Hosts the user told never to save for.
    private(set) var neverSave: Set<String>

    @ObservationIgnored private let world = WKContentWorld.world(name: "eclipse-passwords")
    /// Submit and button-click both report one sign-in; only the first asks.
    @ObservationIgnored private var lastOffer: (key: String, date: Date)?

    private struct Stored: Codable { var credentials: [Credential]; var neverSave: [String] }
    private static var file: URL { SessionFile.url.deletingLastPathComponent().appending(path: "Passwords.bin") }

    private override init() {
        let stored = SecureStorage.read(Self.file).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        canTransfer = !SessionFile.recoveryBlocked && SecureStorage.isAvailable && (stored != nil || !FileManager.default.fileExists(atPath: Self.file.path))
        credentials = stored?.credentials ?? []
        neverSave = Set(stored?.neverSave ?? [])
        super.init()
    }

    private func persist() {
        guard canTransfer else { return }
        do {
            try SecureStorage.write(try JSONEncoder().encode(Stored(credentials: credentials, neverSave: neverSave.sorted())),
                                    to: Self.file)
        } catch { NSLog("%@", "Saving passwords failed: \(error)") }
    }

    /// Produces bytes without mutating memory. The caller commits this alongside the session.
    func transferFile(adding incoming: [Credential]) throws -> (data: Data, credentials: [Credential], conflicts: Int) {
        guard canTransfer, SecureStorage.isAvailable else { throw ProfileTransfer.Failure.locked }
        if FileManager.default.fileExists(atPath: Self.file.path) {
            guard let stored = try? JSONDecoder().decode(Stored.self, from: SecureStorage.readRequired(Self.file)),
                  stored.credentials == credentials, Set(stored.neverSave) == neverSave else { throw ProfileTransfer.Failure.locked }
        } else if !credentials.isEmpty || !neverSave.isEmpty { throw ProfileTransfer.Failure.locked }
        let merged = ProfileTransfer.merge(incoming, into: credentials)
        let bytes = try JSONEncoder().encode(Stored(credentials: merged.credentials, neverSave: neverSave.sorted()))
        return (bytes, merged.credentials, merged.conflicts)
    }

    func acceptTransfer(_ values: [Credential]) { credentials = values }

    // MARK: Matching

    static func matches(_ saved: String, _ page: String) -> Bool { LoginHost.matches(saved, page) }

    func credentials(for host: String) -> [Credential] {
        credentials.filter { Self.matches($0.host, host) }
    }

    // MARK: Editing

    func add(_ credential: Credential) {
        credentials.removeAll { $0.host == credential.host && $0.username == credential.username }
        credentials.append(credential)
        persist()
    }

    func update(_ credential: Credential) {
        guard let i = credentials.firstIndex(where: { $0.id == credential.id }) else { return add(credential) }
        credentials[i] = credential
        persist()
    }

    func delete(_ credential: Credential) {
        credentials.removeAll { $0.id == credential.id }
        persist()
    }

    func allowSaving(_ host: String) {
        neverSave.remove(host)
        persist()
    }

    /// Asks for Touch ID or the Mac password before showing or copying saved passwords.
    static func unlock(reason: String) async -> Bool {
        let context = LAContext()
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }

    // MARK: CSV import

    /// Header-driven, so the column order of each manager doesn't matter. Returns how many were added.
    func importCSV(_ text: String) -> Int {
        let rows = CSV.parse(text)
        guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { return 0 }
        func column(_ names: [String]) -> Int? { header.firstIndex { names.contains($0) } }
        guard let urlColumn = column(["url", "website", "login_uri", "web site", "site"]),
              let userColumn = column(["username", "user name", "login_username", "login", "email"]),
              let passColumn = column(["password", "login_password"]) else { return 0 }
        let otpColumn = column(["otpauth", "otp", "totp", "login_totp", "one-time password"])
        var added = 0
        for row in rows.dropFirst() where row.count > max(urlColumn, userColumn, passColumn) {
            let raw = row[urlColumn].trimmingCharacters(in: .whitespaces)
            let url = URL(string: raw.contains("://") ? raw : "https://" + raw)
            guard let host = url?.host()?.lowercased(), !row[passColumn].isEmpty else { continue }
            let otp = otpColumn.flatMap { row.indices.contains($0) ? row[$0] : nil }.flatMap { $0.isEmpty ? nil : $0 }
            if credentials.contains(where: { $0.host == host && $0.username == row[userColumn] && $0.password == row[passColumn] }) { continue }
            credentials.removeAll { $0.host == host && $0.username == row[userColumn] }
            credentials.append(Credential(host: host, username: row[userColumn], password: row[passColumn], otp: otp))
            added += 1
        }
        persist()
        return added
    }

    // MARK: Pages

    func install(on controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: world, name: "eclipsePasswords")
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
    }

    /// Only secure pages (https or this machine) ever get logins, and only the main frame.
    private static func pageHost(_ frame: WKFrameInfo) -> String? {
        let origin = frame.securityOrigin
        let host = origin.host.lowercased()
        guard frame.isMainFrame, origin.protocol == "https" || WebViewDelegate.isPrivateOrLocal(host: host) else { return nil }
        return host
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let host = Self.pageHost(message.frameInfo), let body = message.body as? [String: Any] else { return (nil, nil) }
        let saved = credentials(for: host)
        switch body["kind"] as? String {
        case "accounts":
            // Usernames only; a password crosses into the page when the user picks an account.
            return (saved.map { ["id": $0.id.uuidString, "username": $0.username, "otp": $0.otp != nil] }, nil)
        case "fill":
            guard let credential = saved.first(where: { $0.id.uuidString == body["id"] as? String }) else { return (nil, nil) }
            return (["username": credential.username, "password": credential.password], nil)
        case "otp":
            guard let otp = saved.first(where: { $0.id.uuidString == body["id"] as? String })?.otp else { return (nil, nil) }
            return (TOTP(otp)?.code(), nil)
        case "passkeys":
            // Names only, and only while the page itself is waiting for a passkey.
            guard let webView = message.webView else { return ([], nil) }
            return (Passkeys.shared.offered(in: webView, host: host).map {
                ["id": $0.credentialId, "username": $0.userName.isEmpty ? $0.userDisplayName : $0.userName]
            }, nil)
        case "passkey":
            if let webView = message.webView, let id = body["id"] as? String { Passkeys.shared.pick(id, in: webView, host: host) }
            return (nil, nil)
        case "save":
            let username = (body["username"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let password = body["password"] as? String ?? ""
            if let webView = message.webView { offerToSave(host: host, username: username, password: password, in: webView) }
            return (nil, nil)
        default:
            return (nil, nil)
        }
    }

    private func offerToSave(host: String, username: String, password: String, in webView: WKWebView) {
        guard !password.isEmpty, !neverSave.contains(host),
              (webView.navigationDelegate as? WebViewDelegate)?.store?.isPrivate != true,
              let window = webView.window, window.attachedSheet == nil else { return }
        let existing = credentials(for: host).first { $0.username == username }
        if existing?.password == password { return }
        let key = "\(host)\n\(username)\n\(password)"
        if let lastOffer, lastOffer.key == key, Date().timeIntervalSince(lastOffer.date) < 10 { return }
        lastOffer = (key, Date())
        let alert = NSAlert()
        alert.messageText = existing == nil ? String(localized: "Save password for \(host)?")
                                            : String(localized: "Update password for \(host)?")
        alert.informativeText = username.isEmpty ? String(localized: "Eclipse keeps it encrypted on this Mac.")
                                                 : String(localized: "Account: \(username). Eclipse keeps it encrypted on this Mac.")
        alert.addButton(withTitle: String(localized: existing == nil ? "Save" : "Update"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.addButton(withTitle: String(localized: "Never for This Site"))
        Task {
            switch await alert.beginSheetModal(for: window) {
            case .alertFirstButtonReturn:
                var credential = existing ?? Credential(host: host, username: username, password: password)
                credential.password = password
                update(credential)
            case .alertThirdButtonReturn:
                neverSave.insert(host)
                persist()
            default: break
            }
        }
    }

    /// Account menu under login fields, plus sign-in capture. Runs in an isolated world; the menu sits
    /// in a closed shadow root and only trusted (real) clicks fill, so the page can't trigger it.
    private static let script = """
        (() => {
          const post = m => window.webkit.messageHandlers.eclipsePasswords.postMessage(m);
          let accounts = [];
          let menu = null;
          const setValue = (input, value) => {
            const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
            setter.call(input, value);
            input.dispatchEvent(new Event('input', { bubbles: true }));
            input.dispatchEvent(new Event('change', { bubbles: true }));
          };
          const visible = el => el.offsetParent !== null || el.getClientRects().length > 0;
          const passwordFields = root => [...(root ?? document).querySelectorAll('input[type="password"]')].filter(visible);
          const userFieldFor = pw => {
            const scope = pw.form ?? document;
            const inputs = [...scope.querySelectorAll('input')].filter(i => visible(i) &&
              /^(text|email|tel|)$/.test(i.type) && i !== pw);
            const before = inputs.filter(i => i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING);
            return before.pop() ?? inputs.find(i => /user|mail|login|name/i.test(i.name + i.id + i.autocomplete)) ?? null;
          };
          const isOTP = i => i.autocomplete === 'one-time-code' ||
            (/otp|totp|2fa|mfa|one.?time|verification|security.?code/i.test(i.name + ' ' + i.id + ' ' + (i.placeholder ?? '')) && i.type !== 'password');
          const closeMenu = () => { menu?.remove(); menu = null; };
          const showMenu = (input, items) => {
            closeMenu();
            if (!items.length) return;
            menu = document.createElement('div');
            const r = input.getBoundingClientRect();
            menu.style.cssText = `position:fixed;z-index:2147483647;left:${r.left}px;top:${r.bottom + 4}px;min-width:${Math.max(r.width, 220)}px`;
            const root = menu.attachShadow({ mode: 'closed' });
            root.innerHTML = `<style>
              .box { font: 13px -apple-system, system-ui; background: rgba(250,250,252,.96); color: #1d1d1f; border-radius: 10px;
                     box-shadow: 0 8px 28px rgba(0,0,0,.18), 0 0 0 .5px rgba(0,0,0,.12); padding: 5px; backdrop-filter: blur(20px); }
              button { all: unset; display: flex; gap: 8px; align-items: center; width: 100%; box-sizing: border-box; padding: 7px 10px; border-radius: 6px; cursor: default; }
              button:hover { background: #0a84ff; color: white; }
              .key { opacity: .6 } .hint { font-size: 11px; opacity: .55; padding: 4px 10px 2px; }
              @media (prefers-color-scheme: dark) { .box { background: rgba(44,44,46,.96); color: #f5f5f7; } }
            </style><div class="box"><div class="hint">Eclipse</div></div>`;
            const box = root.querySelector('.box');
            for (const item of items) {
              const b = document.createElement('button');
              b.innerHTML = '<span class="key"></span><span></span>';
              b.firstChild.textContent = item.icon ?? '🔑';
              b.lastChild.textContent = item.label;
              b.addEventListener('mousedown', e => e.preventDefault());
              b.addEventListener('click', e => { if (e.isTrusted) { closeMenu(); item.action(); } });
              box.append(b);
            }
            document.documentElement.append(menu);
          };
          const offer = async input => {
            if (isOTP(input)) {
              showMenu(input, accounts.filter(a => a.otp).map(a => ({
                label: (a.username || location.hostname) + ' · código',
                action: async () => { const code = await post({ kind: 'otp', id: a.id }); if (code) setValue(input, code); }
              })));
              return;
            }
            const pw = input.type === 'password' ? input : passwordFields(input.form ?? document)[0];
            const loginField = !!pw && (input === pw || input === userFieldFor(pw));
            // Passkey sign-in pages often have no password field: their username field says webauthn.
            const passkeyField = input.type !== 'password' && /^(text|email|tel|)$/.test(input.type) &&
              (loginField || /webauthn|username|email/i.test(input.autocomplete) || /user|mail|login/i.test(input.name + input.id));
            const passkeys = passkeyField ? (await post({ kind: 'passkeys' })) ?? [] : [];
            showMenu(input, passkeys.map(p => ({
              label: (p.username || location.hostname) + ' · passkey', icon: '👤',
              action: () => post({ kind: 'passkey', id: p.id })
            })).concat(loginField ? accounts.map(a => ({
              label: a.username || '(sem usuário)',
              action: async () => {
                const c = await post({ kind: 'fill', id: a.id });
                if (!c) return;
                const user = userFieldFor(pw);
                if (user && c.username) setValue(user, c.username);
                setValue(pw, c.password);
              }
            })) : []));
          };
          // Remembers what was typed, so a page that clears the form on submit still gets saved.
          let pending = null;
          const capture = pw => {
            if (!pw?.value) return;
            pending = { username: userFieldFor(pw)?.value ?? '', password: pw.value };
          };
          const report = () => { if (pending) { post({ kind: 'save', ...pending }); pending = null; } };
          addEventListener('focusin', e => { if (e.target instanceof HTMLInputElement) offer(e.target); }, true);
          // An autofocused field got focus before this script ran: a click on it opens the menu.
          addEventListener('click', e => {
            if (!menu && e.isTrusted && e.target instanceof HTMLInputElement && e.target === document.activeElement) offer(e.target);
          }, true);
          addEventListener('mousedown', e => { if (menu && !e.composedPath().includes(menu)) closeMenu(); }, true);
          addEventListener('keydown', e => {
            if (e.key === 'Escape') closeMenu();
            if (e.key === 'Enter' && e.target instanceof HTMLInputElement) {
              const pw = e.target.type === 'password' ? e.target : passwordFields(e.target.form ?? document)[0];
              capture(pw); setTimeout(report, 300);
            }
          }, true);
          addEventListener('input', e => { if (e.target.type === 'password') capture(e.target); }, true);
          addEventListener('submit', e => { capture(passwordFields(e.target)[0]); report(); }, true);
          addEventListener('click', e => {
            const button = e.target.closest?.('button, input[type="submit"], [role="button"]');
            if (button && pending) setTimeout(report, 300);
          }, true);
          addEventListener('pagehide', report);
          post({ kind: 'accounts' }).then(list => { accounts = list ?? []; });
        })();
        """
}

