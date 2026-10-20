import AppKit
import CryptoKit
import Security
import WebKit

/// A saved passkey, without its private key (that stays in the keychain item's secret data).
nonisolated struct Passkey: Codable, Identifiable, Hashable, Sendable {
    var id: String { credentialId }
    /// base64url, as sites see it.
    let credentialId: String
    let rpId: String
    /// The site's user handle, base64url.
    let userId: String
    let userName: String
    let userDisplayName: String
    var created = Date()
    var signCount: UInt32 = 0
}

/// Passkeys in the login keychain, one generic-password item each: service = RP ID, account =
/// credential ID, the details in the item's attributes and only the P-256 private key as its secret.
nonisolated enum PasskeyStore {
    private static let kind = "Eclipse Passkey"

    /// Every passkey, or the ones for one RP ID. Reads attributes only, never private keys.
    static func all(rpId: String? = nil) -> [Passkey] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrDescription as String: kind,
                                    kSecMatchLimit as String: kSecMatchLimitAll,
                                    kSecReturnAttributes as String: true]
        if let rpId { query[kSecAttrService as String] = rpId }
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
              let items = items as? [[String: Any]] else { return [] }
        return items.compactMap { ($0[kSecAttrGeneric as String] as? Data).flatMap { try? JSONDecoder().decode(Passkey.self, from: $0) } }
            .sorted { ($0.rpId, $0.userName) < ($1.rpId, $1.userName) }
    }

    static func save(_ passkey: Passkey, key: P256.Signing.PrivateKey) -> Bool {
        guard let details = try? JSONEncoder().encode(passkey) else { return false }
        let label = passkey.userName.isEmpty ? passkey.rpId : "\(passkey.rpId) (\(passkey.userName))"
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: passkey.rpId,
                                   kSecAttrAccount as String: passkey.credentialId,
                                   kSecAttrDescription as String: kind,
                                   kSecAttrLabel as String: label,
                                   kSecAttrGeneric as String: details,
                                   kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                   kSecValueData as String: key.rawRepresentation]
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { NSLog("%@", "Saving passkey for \(passkey.rpId) failed (\(status))") }
        return status == errSecSuccess
    }

    static func privateKey(for passkey: Passkey) -> P256.Signing.PrivateKey? {
        var query = itemQuery(passkey)
        query[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess, let data = data as? Data else { return nil }
        return try? P256.Signing.PrivateKey(rawRepresentation: data)
    }

    static func delete(_ passkey: Passkey) {
        SecItemDelete(itemQuery(passkey) as CFDictionary)
    }

    private static func itemQuery(_ passkey: Passkey) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: passkey.rpId,
         kSecAttrAccount as String: passkey.credentialId,
         kSecAttrDescription as String: kind]
    }
}

/// A platform authenticator for websites. WKWebView's own WebAuthn needs an Apple entitlement this
/// build can't have, so a page-world shim takes over `navigator.credentials` for `publicKey` requests
/// and Eclipse plays the authenticator: Touch ID or the Mac password, P-256 keys in the login
/// keychain, "none" attestation. Works on any site that accepts a passkey from an unattested authenticator.
final class Passkeys: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = Passkeys()

    /// Settings › Passkeys. Off: requests go to WebKit as if Eclipse weren't here.
    static let enabledKey = "passkeys.enabled"
    /// Settings › Passkeys. Off: no passkeys in the account menu under login fields.
    static let suggestKey = "passkeys.suggest"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var suggests: Bool { UserDefaults.standard.object(forKey: suggestKey) as? Bool ?? true }

    /// One ceremony at a time, so a page can't stack prompts.
    private var busy = false

    /// Autofill (conditional) requests: the page waits until the user picks one of its passkeys in the
    /// account menu under a login field (Passwords' menu, which the page can't read or click).
    private struct Waiting { let rpId: String, allowed: Set<String>, resume: CheckedContinuation<Passkey?, Never> }
    private var waiting: [ObjectIdentifier: Waiting] = [:]

    func install(on controller: WKUserContentController) {
        controller.addScriptMessageHandler(self, contentWorld: .page, name: "eclipsePasskeys")
        controller.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false,
                                              in: .page))
    }

    /// A DOMException name and message; the shim rethrows it as that exception.
    private struct Failure: Error {
        let name: String, message: String
        static let cancelled = Failure(name: "NotAllowedError", message: "The operation either timed out or was not allowed.")
    }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let origin = message.frameInfo.securityOrigin
        let host = origin.host.lowercased()
        do {
            guard WebAuthn.isSecure(scheme: origin.protocol, host: host) else {
                throw Failure(name: "SecurityError", message: "Passkeys need a secure (https) page.")
            }
            guard Self.isEnabled else { throw Failure(name: "FallbackError", message: "") }
            guard let body = message.body as? [String: Any], let webView = message.webView else { throw Failure.cancelled }
            if body["kind"] as? String == "cancel" {
                stopWaiting(in: webView)
                return (nil, nil)
            }
            guard let options = body["publicKey"] as? [String: Any] else { throw Failure.cancelled }
            let page = WebAuthn.origin(scheme: origin.protocol, host: host, port: origin.port)
            // A frame from another site reports the top page too, as browsers do.
            let top = webView.url.flatMap { url in
                url.scheme.map { WebAuthn.origin(scheme: $0, host: url.host()?.lowercased() ?? "", port: url.port ?? 0) }
            }
            func context() throws -> Context {
                guard let window = webView.window, window.attachedSheet == nil, !busy else { throw Failure.cancelled }
                return Context(host: host, origin: page, topOrigin: top == page ? nil : top, window: window)
            }

            if body["kind"] as? String == "get", body["mediation"] as? String == "conditional" {
                guard message.frameInfo.isMainFrame else { throw Failure.cancelled }
                let rpId = try rpId(options["rpId"] as? String, host: host)
                let passkey = await waitForPick(in: webView, rpId: rpId, allowed: Self.ids(options["allowCredentials"]))
                guard let passkey else { throw Failure.cancelled }
                let context = try context()
                busy = true
                defer { busy = false }
                return (try await sign(passkey, rpId: rpId, options, context), nil)
            }

            let context = try context()
            busy = true
            defer { busy = false }
            switch body["kind"] as? String {
            case "create": return (try await create(options, context), nil)
            case "get": return (try await get(options, context), nil)
            default: throw Failure.cancelled
            }
        } catch let failure as Failure {
            return (nil, "\(failure.name): \(failure.message)")
        } catch {
            return (nil, "\(Failure.cancelled.name): \(error.localizedDescription)")
        }
    }

    private struct Context { let host: String, origin: String, topOrigin: String?, window: NSWindow }

    private func rpId(_ requested: String?, host: String) throws -> String {
        let rpId = requested?.lowercased() ?? host
        guard WebAuthn.isValid(rpId: rpId, for: host) else {
            throw Failure(name: "SecurityError", message: "“\(rpId)” is not a valid RP ID for this page.")
        }
        return rpId
    }

    // MARK: Registration

    private func create(_ options: [String: Any], _ context: Context) async throws -> [String: Any] {
        let rp = options["rp"] as? [String: Any] ?? [:]
        let rpId = try rpId(rp["id"] as? String, host: context.host)
        guard let challenge = options["challenge"] as? String, let user = options["user"] as? [String: Any],
              let userId = user["id"] as? String, let handle = Data(base64URL: userId), (1...64).contains(handle.count)
        else { throw Failure(name: "TypeError", message: "Invalid publicKey options.") }
        // An empty list means the defaults, which include ES256.
        let algorithms = (options["pubKeyCredParams"] as? [[String: Any]] ?? []).compactMap { $0["alg"] as? Int }
        guard algorithms.isEmpty || algorithms.contains(-7) else {
            throw Failure(name: "NotSupportedError", message: "Only ES256 passkeys are supported.")
        }
        let userName = user["name"] as? String ?? ""
        let saved = PasskeyStore.all(rpId: rpId)
        let excluded = Self.ids(options["excludeCredentials"])

        guard await PasskeySheet.confirmSave(userName: userName, rpId: rpId, in: context.window),
              await Passwords.unlock(reason: String(localized: "save a passkey for \(rpId)")) else { throw Failure.cancelled }
        // Only after consent, so a page can't probe which passkeys exist.
        if saved.contains(where: { excluded.contains($0.credentialId) }) {
            throw Failure(name: "InvalidStateError", message: "A passkey for this account is already saved.")
        }

        var idBytes = Data(count: 32)
        guard idBytes.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess
        else { throw Failure.cancelled }
        let key = P256.Signing.PrivateKey()
        let passkey = Passkey(credentialId: idBytes.base64URL, rpId: rpId, userId: userId, userName: userName,
                              userDisplayName: user["displayName"] as? String ?? userName)
        guard PasskeyStore.save(passkey, key: key) else {
            throw Failure(name: "UnknownError", message: "The passkey couldn't be saved to the keychain.")
        }
        // Same account again replaces its old passkey, as resident keys do.
        for old in saved where old.userId == userId { PasskeyStore.delete(old) }

        let authData = WebAuthn.authenticatorData(rpId: rpId, flags: WebAuthn.registrationFlags, signCount: 0,
                                                  credential: (idBytes, key.publicKey))
        let clientData = WebAuthn.clientData(type: "webauthn.create", challenge: challenge, origin: context.origin,
                                             topOrigin: context.topOrigin)
        return ["id": passkey.credentialId,
                "clientDataJSON": clientData.base64URL,
                "attestationObject": WebAuthn.attestationObject(authenticatorData: authData).base64URL,
                "authenticatorData": authData.base64URL,
                "publicKey": key.publicKey.derRepresentation.base64URL]
    }

    // MARK: Sign-in

    private func get(_ options: [String: Any], _ context: Context) async throws -> [String: Any] {
        let rpId = try rpId(options["rpId"] as? String, host: context.host)
        let candidates = Self.matching(rpId: rpId, allowed: Self.ids(options["allowCredentials"]))
        guard !candidates.isEmpty,
              let passkey = await PasskeySheet.choose(from: candidates, rpId: rpId, in: context.window)
        else { throw Failure.cancelled }
        return try await sign(passkey, rpId: rpId, options, context)
    }

    private func sign(_ passkey: Passkey, rpId: String, _ options: [String: Any], _ context: Context) async throws -> [String: Any] {
        guard let challenge = options["challenge"] as? String else {
            throw Failure(name: "TypeError", message: "Invalid publicKey options.")
        }
        guard await Passwords.unlock(reason: String(localized: "sign in to \(rpId) as \(passkey.userName)")),
              let key = PasskeyStore.privateKey(for: passkey) else { throw Failure.cancelled }

        // ponytail: the counter stays 0 ("not supported"), as synced passkeys report; store it if a site needs one.
        let authData = WebAuthn.authenticatorData(rpId: rpId, flags: WebAuthn.assertionFlags, signCount: passkey.signCount)
        let clientData = WebAuthn.clientData(type: "webauthn.get", challenge: challenge, origin: context.origin,
                                             topOrigin: context.topOrigin)
        return ["id": passkey.credentialId,
                "clientDataJSON": clientData.base64URL,
                "authenticatorData": authData.base64URL,
                "signature": try WebAuthn.signature(authenticatorData: authData, clientData: clientData, key: key).base64URL,
                "userHandle": passkey.userId]
    }

    /// Credential IDs from a list of PublicKeyCredentialDescriptors.
    private static func ids(_ list: Any?) -> Set<String> {
        Set((list as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
    }

    /// An empty allow list asks for any passkey saved for the site (discoverable credentials).
    private static func matching(rpId: String, allowed: Set<String>) -> [Passkey] {
        PasskeyStore.all(rpId: rpId).filter { allowed.isEmpty || allowed.contains($0.credentialId) }
    }

    // MARK: Autofill

    private func waitForPick(in webView: WKWebView, rpId: String, allowed: Set<String>) async -> Passkey? {
        stopWaiting(in: webView)
        // ponytail: a page that navigates away without aborting leaves its request here until the next
        // one replaces it; `offered` checks the host, so it never leaks to another site.
        return await withCheckedContinuation { waiting[ObjectIdentifier(webView)] = Waiting(rpId: rpId, allowed: allowed, resume: $0) }
    }

    private func stopWaiting(in webView: WKWebView) {
        waiting.removeValue(forKey: ObjectIdentifier(webView))?.resume.resume(returning: nil)
    }

    /// The passkeys to list under a login field: only while the page on `host` is waiting for one.
    func offered(in webView: WKWebView, host: String) -> [Passkey] {
        guard Self.suggests, let request = waiting[ObjectIdentifier(webView)], WebAuthn.isValid(rpId: request.rpId, for: host)
        else { return [] }
        return Self.matching(rpId: request.rpId, allowed: request.allowed)
    }

    /// The user picked a passkey in the menu; the waiting request goes on to Touch ID and signs.
    func pick(_ id: String, in webView: WKWebView, host: String) {
        guard let passkey = offered(in: webView, host: host).first(where: { $0.credentialId == id }) else { return }
        waiting.removeValue(forKey: ObjectIdentifier(webView))?.resume.resume(returning: passkey)
    }

    /// Page-world shim. Binary fields cross to Eclipse as base64url and come back as ArrayBuffers on
    /// objects shaped like PublicKeyCredential; anything that isn't a `publicKey` request goes to WebKit.
    private static let script = """
        (() => {
          const container = navigator.credentials;
          if (!container || !window.isSecureContext || !window.webkit?.messageHandlers?.eclipsePasskeys) return;
          const post = m => window.webkit.messageHandlers.eclipsePasskeys.postMessage(m);
          const bytes = v => v instanceof ArrayBuffer ? new Uint8Array(v) : new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
          const encode = v => {
            if (v == null) return undefined;
            let s = '';
            for (const b of bytes(v)) s += String.fromCharCode(b);
            return btoa(s).replace(/\\+/g, '-').replace(/\\//g, '_').replace(/=+$/, '');
          };
          const decode = s => {
            if (s == null) return null;
            const raw = atob(s.replace(/-/g, '+').replace(/_/g, '/'));
            const out = new Uint8Array(raw.length);
            for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
            return out.buffer;
          };
          const descriptors = list => (list ?? []).map(d => ({ type: d.type, id: encode(d.id) }));
          // Eclipse replies "Name: message"; rethrow it as that DOMException.
          const failure = e => {
            const text = String(e?.message ?? e), i = text.indexOf(': ');
            const name = i < 0 ? 'NotAllowedError' : text.slice(0, i), message = i < 0 ? text : text.slice(i + 2);
            return name === 'TypeError' ? new TypeError(message) : new DOMException(message, name);
          };
          const abortable = (signal, promise) => !signal ? promise : new Promise((resolve, reject) => {
            const abort = () => reject(signal.reason ?? new DOMException('The operation was aborted.', 'AbortError'));
            if (signal.aborted) return abort();
            signal.addEventListener('abort', abort, { once: true });
            promise.then(resolve, reject);
          });
          // Own properties shadow the native getters, so instanceof works and nothing throws.
          const adopt = (object, type) => { if (type?.prototype) Object.setPrototypeOf(object, type.prototype); return object; };
          const transports = ['internal', 'hybrid'];
          const credential = (r, response, json, extensions) => adopt({
            id: r.id, rawId: decode(r.id), type: 'public-key', authenticatorAttachment: 'platform', response,
            getClientExtensionResults: () => extensions,
            toJSON: () => ({ id: r.id, rawId: r.id, type: 'public-key', authenticatorAttachment: 'platform',
                             response: json, clientExtensionResults: extensions })
          }, window.PublicKeyCredential);

          const create = container.create.bind(container), get = container.get.bind(container);
          container.create = function (options) {
            const pk = options?.publicKey;
            if (!pk || pk.authenticatorSelection?.authenticatorAttachment === 'cross-platform') return create(options);
            try {
              const request = { kind: 'create', publicKey: {
                rp: { id: pk.rp?.id, name: pk.rp?.name },
                user: { id: encode(pk.user?.id), name: pk.user?.name, displayName: pk.user?.displayName },
                challenge: encode(pk.challenge),
                pubKeyCredParams: (pk.pubKeyCredParams ?? []).map(p => ({ type: p.type, alg: p.alg })),
                excludeCredentials: descriptors(pk.excludeCredentials)
              } };
              const extensions = pk.extensions?.credProps ? { credProps: { rk: true } } : {};
              return abortable(options.signal, post(request).then(r => {
                const json = { clientDataJSON: r.clientDataJSON, attestationObject: r.attestationObject,
                               authenticatorData: r.authenticatorData, publicKey: r.publicKey, publicKeyAlgorithm: -7, transports };
                const response = adopt({
                  clientDataJSON: decode(r.clientDataJSON), attestationObject: decode(r.attestationObject),
                  getTransports: () => transports.slice(), getAuthenticatorData: () => decode(r.authenticatorData),
                  getPublicKey: () => decode(r.publicKey), getPublicKeyAlgorithm: () => -7, toJSON: () => json
                }, window.AuthenticatorAttestationResponse);
                return credential(r, response, json, extensions);
              }, e => { if (failure(e).name === 'FallbackError') return create(options); throw failure(e); }));
            } catch (e) { return Promise.reject(new TypeError(String(e?.message ?? e))); }
          };
          container.get = function (options) {
            const pk = options?.publicKey;
            if (!pk) return get(options);
            const conditional = options.mediation === 'conditional';
            // Autofill: Eclipse lists the passkeys under the login field; the request waits for a pick.
            if (conditional) options.signal?.addEventListener('abort', () => post({ kind: 'cancel' }), { once: true });
            try {
              const request = { kind: 'get', mediation: conditional ? 'conditional' : undefined, publicKey: {
                rpId: pk.rpId, challenge: encode(pk.challenge), allowCredentials: descriptors(pk.allowCredentials)
              } };
              return abortable(options.signal, post(request).then(r => {
                const json = { clientDataJSON: r.clientDataJSON, authenticatorData: r.authenticatorData,
                               signature: r.signature, userHandle: r.userHandle };
                const response = adopt({
                  clientDataJSON: decode(r.clientDataJSON), authenticatorData: decode(r.authenticatorData),
                  signature: decode(r.signature), userHandle: decode(r.userHandle), toJSON: () => json
                }, window.AuthenticatorAssertionResponse);
                return credential(r, response, json, {});
              }, e => { if (failure(e).name === 'FallbackError') return get(options); throw failure(e); }));
            } catch (e) { return Promise.reject(new TypeError(String(e?.message ?? e))); }
          };

          if (!window.PublicKeyCredential) {
            Object.defineProperty(window, 'PublicKeyCredential', { value: class PublicKeyCredential {}, writable: true, configurable: true });
          }
          const statics = {
            isUserVerifyingPlatformAuthenticatorAvailable: async () => true,
            // The account menu only runs in the top page.
            isConditionalMediationAvailable: async () => window === window.top,
            getClientCapabilities: async () => ({ conditionalCreate: false, conditionalGet: window === window.top, hybridTransport: false,
              passkeyPlatformAuthenticator: true, userVerifyingPlatformAuthenticator: true, relatedOrigins: false })
          };
          for (const [name, value] of Object.entries(statics)) {
            Object.defineProperty(PublicKeyCredential, name, { value, writable: true, configurable: true });
          }
        })();
        """
}
