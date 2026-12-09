# Mac Transfer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Transfer selected spaces and optional credentials by encrypted clipboard, then publish a signed update-capable release.

**Architecture:** A pure portable format validates and encrypts data. An app adapter commits session, vault and receipt together using recoverable encrypted storage. Native SwiftUI provides export, preview and import. Sparkle provides authenticated updates.

**Tech Stack:** Swift 6, SwiftUI, CryptoKit, CommonCrypto, Security, Sparkle via Swift Package Manager.

**Spec:** `docs/superpowers/specs/2026-12-09-mac-transfer-design.md` (approved by user).

## Global Constraints

- Preserve existing workspace changes; work in `.local/mac-transfer` branch `feat/mac-transfer`.
- No cookies, authenticated sessions, passkeys, extensions, avatars or general preferences.
- Maximum text 32 MiB; folder depth 16. New object IDs preserve internal references.
- Optional global vault export requires local authentication. Never log secrets.
- Do not replace the running installed app. Initial installation is manual.

## Review Focus

- Crash during multi-file import: durable rollback journal must finish before session or vault reads.
- Locked destination vault: never import into an apparently empty but unreadable vault.
- Changed destination between preview and apply: merge against live destination and preserve credentials.
- Crafted recursive input: bound JSON nesting before recursive Codable decoding.
- Clipboard replacement: never erase unrelated user clipboard content.

### Task 1: Portable format and recovery

**Files:** Create `Browser/Model/ProfileTransfer.swift`, `Browser/Model/TransferTransaction.swift`; create `scripts/check-transfer.swift`, `scripts/check-transfer.sh`.

**Interfaces:** `ProfileTransfer.encode(_:password:) throws -> String`, `decode(_:password:) throws -> Package`, `remap(_:) -> [SpaceState]`; transaction `recover(in:) throws`, `commit(_:in:) throws`.

- [x] Write runnable synthetic checks for encryption round trip, wrong password, tampering, bounds, remapping, duplicate IDs and transaction recovery/failure.
- [x] Run `scripts/check-transfer.sh`; expect missing-symbol failure.
- [x] Implement versioned PBKDF2-HMAC-SHA256 (600,000 iterations), AES-256-GCM envelope with fixed parameters; validate JSON nesting and model references.
- [x] Implement encrypted journal of previous file bytes and atomic writes, recover before data reads; keep journal after failure and block further writes until recovery succeeds.
- [x] Run check; expect PASS.

### Task 2: Native migration flow

**Files:** Create `Browser/Model/BrowserStore+Transfer.swift`, `Browser/Views/TransferSettingsView.swift`; modify `Session.swift`, `SecureStorage.swift`, `Passwords.swift`, `SettingsView.swift`, `BrowserApp.swift`, `Localizable.xcstrings`.

**Interfaces:** `BrowserStore.importTransfer(_:) throws`, vault merge and throwing persistence; settings case `.transfer`.

- [x] Add checks for existing-credential preservation, repeated package receipt, invalid URL rejection and interrupted transaction persistence.
- [x] Run synthetic check before implementation; expect failure.
- [x] Add export selection, optional authenticated credentials, password confirmation, clipboard copy, paste/decrypt preview, explicit import, error and success UI.
- [x] Integrate transaction recovery before any secure read/write; expose errors. Apply memory state only after durable commit.
- [x] Run checks, Debug build, passwords and secure-storage checks. Capture transfer UI using synthetic session.

### Task 3: Signed updates and publication

**Files:** Create `Browser/Model/AppUpdates.swift`, `scripts/release.sh`; modify Xcode project, Info.plist, menu and General settings; update README and CONTINUITY.

**Interfaces:** Sparkle `SPUStandardUpdaterController`, release appcast at GitHub latest release asset URL.

- [x] Pin current stable Sparkle 2, generate EdDSA key into login Keychain and embed public key only.
- [x] Enable scheduled checks and user-controlled automatic downloads; disable updater in synthetic Debug runs.
- [x] Add packaging script with signature verification, EdDSA archive signature, generated appcast and checksum.
- [x] Build Debug and Release; verify embedded framework and app signatures. Verify update archive signature against embedded public key and reject tampering.
- [x] Review whole change with fresh reviewer; fix material findings and rerun affected checks.
- [x] Commit only reviewed task changes, publish 0.9.0 release with DMG, signed appcast and checksums. Verify download URLs and metadata.

## Execution ledger

- Approved design; inline execution authorized by “pode seguir”.
- Isolated worktree created from `77b5e98`; original workspace preserved.
- Pre-flight: format types feed UI adapter; transaction serves both vault/session initialization; Sparkle independent of transfer.
- Publication already authorized by original request and approved design. No further permission prompt needed.

## Evidence

- Task 1 complete: `check-transfer.sh` PASS (encryption, wrong password, tampering, bounds, IDs, references, duplicate package, concurrency and journal recovery). `check-passwords.sh`, `check-secure-storage.sh`, `check-zen.sh` PASS.
- Task 2 complete: signed Debug build succeeded; `check-transfer-app.sh` PASS in normal and corrupt-vault processes. Exercises stale preview, changed-on-disk vault, durable session/vault/receipt, lazy restored tabs, unrelated clipboard preservation and test-only termination. Language check PASS; Portuguese transfer screenshot inspected.
- Task 3 validation: universal x86_64/arm64 Release succeeded; deep/strict codesign PASS; get-task-allow absent; Ed25519 verification against embedded key PASS, altered DMG rejected. Sparkle engine discovered build 19 from signed feed and rejected altered feed, without installing anything.
- Independent review completed. Fixed concurrency with one storage lock; journal encrypted including legacy plaintext backups; vault revalidated on disk; TOTP parser bounded; synthetic termination/defaults isolated; Release debug entitlement removed; signing script validates embedded key, archive signature and feed metadata; clipboard/status fixes included.
- Watched failing checks before fixes: concurrent recovery interrupted commit; TOTP accepted `digits=0`; changed vault allowed import. All corresponding checks now pass.
- Integration/publication authorized by original request and approved design. Distribution remains Apple Development without notarization; first installation manual.
- Publication command and remote verification recorded in release metadata after the final source commit.
