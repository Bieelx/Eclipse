# Phase 0 — Apple Passwords in WKWebView

Status: investigation and isolated prototype. No successful password, verification-code, or passkey authentication has been demonstrated. This is not the MVP.

## Environment and reproducibility

- Observed host: macOS 27.0.1, build 26A434, Apple Silicon.
- Initially only Command Line Tools were selected. The user installed Xcode during the investigation.
- Current Xcode: 27.0 (27A266a), bundled macOS SDK 27.0.
- Application deployment target: macOS 26.0.
- Signing: ad hoc, no associated domains, no managed browser passkey entitlement, no App Sandbox in this diagnostic target.
- The prototype uses a nonpersistent website data store and nonpersistent extension controller. It does not read an existing browser profile or log credentials.
- `xcodebuild` succeeded with the bundled SDK. A separate attempt to use the existing CLT SDK 26.5 from Xcode 27 failed SDK discovery/deserialization. This is a toolchain limitation, not proof of an application error.
- Swift compilation using the CLT SDK path also succeeded earlier. It is not a substitute for an actual macOS 26 runtime test.
- No tests have run on macOS 26. Test this target there before calling compatibility verified.

## 1. Official iCloud Passwords extension

### Chrome package

Downloaded the official Apple-published Chrome Web Store package, without changing its code:

- Extension ID: `pejdijmoenmkgeppbflobdenhhabjlaj`
- Version: `3.4.0`, manifest v3, background service worker.
- Downloaded CRX SHA-256: `610ddd342cab1f66c317da9a24206839829a7ba10376afbb21c94781c3d84f26`.
- Third-party resources are stored in ignored `.local/`; they are not redistributed in Git.

Observed:

1. `WKWebExtension(resourceBaseURL:)` parsed the unmodified extracted package.
2. `WKWebExtensionController.load` loaded its context.
3. The background script failed with:

```text
TypeError: undefined is not an object (evaluating 'chrome.webNavigation.onHistoryStateUpdated.addListener')
```

4. The public native-messaging delegate was never reached.
5. Password and verification-code AutoFill did not become operational.

This is a runtime incompatibility in the tested combination, not a conclusion that every extension or WebKit version fails. The probe granted the extension's requested API permissions and confined host access to `http://localhost/*`.

Static inspection confirms that the extension requests `nativeMessaging` and calls `chrome.runtime.connectNative("com.apple.passwordmanager")`. WebKit exposes public delegate methods for the browser to service native messaging. Loading unpacked resources does not automatically connect them to Apple's system helper.

The probe intentionally has no adapter for Apple's helper. If its delegate is reached, it returns its own explicit diagnostic error and does not execute a host. Such an error is **not** an Apple authorization rejection. No private helper protocol, identity spoofing, or private API was used.

Sources: [Apple extension listing](https://chromewebstore.google.com/detail/icloud-passwords/pejdijmoenmkgeppbflobdenhhabjlaj), [WebKit extension API announcement](https://webkit.org/blog/16574/webkit-features-in-safari-18-4/), [WKWebExtensionControllerDelegate](https://developer.apple.com/documentation/webkit/wkwebextensioncontrollerdelegate), [native messaging](https://developer.apple.com/documentation/safariservices/messaging-between-the-app-and-javascript-in-a-safari-web-extension).

## 2. Passkeys

The local fixture is served from a trustworthy loopback origin; the page reported `isSecureContext == true`. Testing a `file:` page or injecting a fake HTTPS base URL would not establish the same conditions.

Observed baseline:

```json
{"secureContext":true,"publicKeyCredential":true,"platformAuthenticator":false,"conditionalMediation":false}
```

`ASAuthorizationWebBrowserPublicKeyCredentialManager` initially reported `notDetermined` (2). An explicit authorization request returned `authorized` (0). After restarting, it still reported `authorized`, but both WebKit availability methods remained false on the fixture. **User authorization alone did not demonstrate usable passkeys.** Availability queries also do not prove why a request fails or replace actual registration/assertion tests.

Documented routes:

- For a normal app and its own service: associated domains (`com.apple.developer.associated-domains`, `webcredentials:<domain>`) plus the corresponding website association. Arbitrary third-party websites cannot simply be declared as the app's own service.
- For a browser making requests for arbitrary relying parties: `com.apple.developer.web-browser.public-key-credential`. Apple documents this as a managed capability, requested by an organization's Account Holder and reviewed by Apple. Merely adding a Boolean to an ad-hoc signature is not the approval process.
- `WKWebView` handles WebAuthn itself; using public browser credential APIs requires distinguishing user consent from application capabilities.

The baseline target does not add unapproved entitlements. A positive test with an approved profile, appropriate associated domain, or actual macOS 26 device remains pending.

Sources: [Passkey use in web browsers](https://developer.apple.com/documentation/authenticationservices/passkey-use-in-web-browsers), [Supporting passkeys](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys), [Browser entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.web-browser.public-key-credential).

## 3. Other public AutoFill APIs

| API / route | What it provides | Result / limit |
| --- | --- | --- |
| `ASAuthorizationPasswordProvider` + `ASAuthorizationController.performRequests` | App credential authorization request | Actual request returned `com.apple.AuthenticationServices.AuthorizationError` code `1004` (`failed`) in this baseline. The code alone does not prove the cause. No credential returned. |
| `ASAuthorizationController.performAutoFillAssistedRequests` | Inline presentation for supported platforms | SDK header explicitly marks this unavailable on macOS. Do not transplant an iOS solution. |
| HTML `autocomplete` attributes | Username, password and one-time-code field semantics | Fixture includes these; markup is not proof of Apple Passwords integration. Visual/password/TOTP completion remains unverified. |
| AppKit `NSTextContentType` | Native field semantics such as username/password/oneTimeCode | Public and available on macOS; does not itself expose the Apple Passwords vault or grant a website credential bridge. No positive test of this route claimed. |
| AutoFill Credential Provider extensions | Supply a password manager's own credentials | Provider-side integration, not an API for enumerating Apple's saved passwords or TOTP secrets. |
| `ASWebAuthenticationSession` | An app's web authentication flow | On macOS uses the default compatible browser or Safari. Does not solve AutoFill inside arbitrary tabs of our WKWebView. |

No public general-purpose API for reading the user's entire Passwords vault or TOTP seeds was identified in this investigation. This is a research finding, not a claim that private system behavior has been exhaustively analyzed. We should keep credentials in Passwords rather than copy them into session JSON.

Sources: [ASAuthorizationPasswordProvider](https://developer.apple.com/documentation/authenticationservices/asauthorizationpasswordprovider), [HTML AutoFill semantics](https://developer.apple.com/documentation/security/enabling-password-autofill-on-an-html-input-element), [NSTextContentType](https://developer.apple.com/documentation/appkit/nstextcontenttype), [ASCredentialIdentityStore](https://developer.apple.com/documentation/authenticationservices/ascredentialidentitystore), [ASWebAuthenticationSession](https://developer.apple.com/documentation/authenticationservices/aswebauthenticationsession).

The Apple documentation page titled “Password use in web browsers” currently discusses WebAuthentication and public-key types. Its title is not sufficient evidence that generic username/password AutoFill is available in arbitrary macOS WKWebView tabs.

## Run the prototype

Build:

```sh
./scripts/build-probe.sh
```

Check the actual app process using a loopback HTTP fixture (Python 3, standard library only):

```sh
python3 scripts/check-probe.py
python3 scripts/check-probe.py --credential-requests
python3 scripts/check-probe.py --webauthn-request
python3 scripts/check-probe.py --extension .local/icloud-passwords
```

The extension check deliberately fails when the package never reaches native messaging. A passing baseline smoke check verifies navigation and that availability queries complete; it does **not** assert that credentials work.

Interactive use, from the repository root:

```sh
python3 -m http.server 8765 --bind 127.0.0.1 --directory PasswordProbe/Fixtures
```

In another terminal:

```sh
open build/DerivedData/Build/Products/Debug/PasswordProbe.app
```

The app provides request buttons, a resizable diagnostic sidebar, and an unpacked-extension folder picker. To test genuine password/TOTP suggestions, use a disposable localhost credential in Passwords. Do not enter real account credentials into a fixture. The form cannot submit, and the probe never reads field values. Manual passkey creation changes the credential store only when the user completes the system dialog; its credential is disposable and can be removed afterward. A returned WebAuthn credential is still not server-verified login.

The probe is an isolated diagnostic tool, not a production browser. Its signing and sandbox configuration must be revisited before the MVP.

## Product implications

The native browser MVP can be built independently, but seamless Apple Passwords integration is not a solved requirement. No private-API fallback has been authorized or used. Report this limitation before treating the browser as a replacement for Zen.

Keep Phase 2 extension support separate from this narrow Phase 0 experiment. Native-password integration is not made functional simply by adding an extension manager UI.

## Handoff update

The user explicitly approved proceeding with the MVP while Apple Passwords integration remains pending.

The Firefox edition 3.3.0 was downloaded from [Apple's Mozilla listing](https://addons.mozilla.org/en-US/firefox/addon/icloud-passwords/) and its SHA-256 verified against the Mozilla API: `9f89fbfb0b052453437c6eec8940c62314a9fc24fd31bffcbcfcfb66c106e933`. Its runtime attempt timed out before the diagnostic window appeared. That attempt does not establish Firefox-package compatibility. Chrome's actual runtime failure remains preserved in `evidence/extension-chrome.txt`.

Intermittent direct executable launches created no window. The smoke runner now uses LaunchServices (`open -n -W`) and the probe has a stable scene ID with explicit presentation. The latest run passed navigation/availability checks and completed a request-level WebAuthn call with `NotAllowedError: The document is not focused.` This is a focus/precondition failure, **not** proof of an entitlement rejection. A focused, user-driven registration/assertion test remains pending.

The latest launcher-based build reported passkey authorization state 2 again. Earlier state 0 observations belong to their specific builds/runs; persistence across signature changes has not been established. Launcher exit codes do not propagate the app's own exit code, so the checker also validates its diagnostic summary.

Latest normal Xcode build: **BUILD SUCCEEDED**. Actual browser MVP code is not yet present.
