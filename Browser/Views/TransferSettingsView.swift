import SwiftUI

struct TransferSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @State private var selected: Set<UUID> = []
    @State private var initialized = false
    @State private var includePasswords = false
    @State private var exportPassword = ""
    @State private var confirmation = ""
    @State private var incoming = ""
    @State private var importPassword = ""
    @State private var preview: ProfileTransfer.Package?
    @State private var conflicts = 0
    @State private var busy = false
    @State private var status = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Label("Take Eclipse to another Mac", systemImage: "macbook.and.ipad")
                    .font(.headline)
                Text("Choose your spaces, copy the encrypted transfer, then paste it into Eclipse on your other Mac. Keep the transfer password separate.")
                Text("Transfers web tabs, Essentials, pins and folders. Websites require a new login. Cookies, passkeys, extensions, avatars and general settings are not included.")
                    .foregroundStyle(.secondary)
            }
            Section("Send to another Mac") {
                ForEach(store.spaces) { space in
                    Toggle(space.name, isOn: Binding(
                        get: { selected.contains(space.id) },
                        set: { if $0 { selected.insert(space.id) } else { selected.remove(space.id) } }
                    ))
                }
                Toggle("Include passwords and verification codes", isOn: $includePasswords)
                if includePasswords {
                    Text("The password vault is shared by all spaces. This includes every saved account, even accounts outside the selected spaces. Requires Touch ID or your Mac password.")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Transfer password") {
                    SecureField("Transfer password (at least 12 characters)", text: $exportPassword)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
                LabeledContent("Confirm transfer password") {
                    SecureField("Confirm transfer password", text: $confirmation)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }
                if selected.isEmpty {
                    Text("Select at least one space to transfer.")
                        .foregroundStyle(.secondary)
                } else if exportPassword.count < 12 {
                    Text("Create a transfer password with at least 12 characters and confirm it to enable copying.")
                        .foregroundStyle(.secondary)
                } else if exportPassword != confirmation {
                    Text("Repeat the same transfer password in the confirmation field to enable copying.")
                        .foregroundStyle(.secondary)
                }
                Button("Copy encrypted transfer", systemImage: "doc.on.doc") { export() }
                    .disabled(selected.isEmpty || exportPassword.count < 12 || exportPassword != confirmation)
            }
            Section("Receive from another Mac") {
                Text("Paste the encrypted text copied from Eclipse. Existing spaces and saved accounts will be kept.")
                    .foregroundStyle(.secondary)
                TextEditor(text: $incoming)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 88)
                    .accessibilityLabel("Encrypted transfer text")
                    .overlay(alignment: .topLeading) {
                        if incoming.isEmpty {
                            Text(verbatim: ProfileTransfer.prefix + "…")
                                .font(.system(.caption, design: .monospaced)).foregroundStyle(.tertiary)
                                .padding(5).allowsHitTesting(false)
                        }
                    }
                SecureField("Transfer password", text: $importPassword)
                Button("Review transfer", systemImage: "lock.open") { decrypt() }
                    .disabled(incoming.isEmpty || importPassword.isEmpty)
                if let preview {
                    LabeledContent("Spaces", value: preview.spaces.map(\.name).joined(separator: ", "))
                    LabeledContent("Passwords", value: String(preview.credentials.count))
                    if conflicts > 0 {
                        Text("\(conflicts) existing accounts will be preserved. Their passwords will not be replaced.")
                            .foregroundStyle(.secondary)
                    }
                    Button("Import reviewed transfer", systemImage: "square.and.arrow.down") { apply(preview) }
                        .buttonStyle(.borderedProminent)
                }
            }
            if busy { Section { ProgressView("Preparing transfer…") } }
            if !status.isEmpty { Section { Label(status, systemImage: "checkmark.circle").foregroundStyle(.green) } }
            if store.isPrivate {
                Section { Text("Open a regular window to transfer browser data.") }
            }
        }
        .formStyle(.grouped)
        .disabled(busy || store.isPrivate)
        .onAppear {
            if !initialized { selected = Set(store.spaces.map(\.id)); initialized = true }
        }
        .onChange(of: incoming) { _, value in preview = nil; if !value.isEmpty { status = "" } }
        .onChange(of: importPassword) { preview = nil }
        .alert("Transfer could not be completed", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func export() {
        busy = true; status = ""
        let clipboardVersion = NSPasteboard.general.changeCount
        Task { @MainActor in
            defer { busy = false }
            if includePasswords {
                guard Passwords.shared.canTransfer else { error = ProfileTransfer.Failure.locked.localizedDescription; return }
                guard await Passwords.unlock(reason: String(localized: "Export passwords to another Mac")) else { return }
            }
            do {
                let credentials = includePasswords ? try Passwords.shared.transferFile(adding: []).credentials : []
                let package = ProfileTransfer.Package(
                    spaces: store.spaces.filter { selected.contains($0.id) }.map(SpaceState.init), credentials: credentials)
                let password = exportPassword
                let text = try await Task.detached(priority: .userInitiated) { try ProfileTransfer.encode(package, password: password) }.value
                try TransferClipboard.copy(text, expectedChangeCount: clipboardVersion)
                exportPassword = ""; confirmation = ""
                status = String(localized: "Encrypted transfer copied. Paste it into Eclipse on your other Mac.")
            } catch { self.error = error.localizedDescription }
        }
    }

    private func decrypt() {
        busy = true; status = ""; preview = nil
        let text = incoming, password = importPassword
        Task { @MainActor in
            defer { busy = false }
            do {
                let package = try await Task.detached(priority: .userInitiated) { try ProfileTransfer.decode(text, password: password) }.value
                conflicts = try store.checkTransfer(package)
                preview = package
            } catch { self.error = error.localizedDescription }
        }
    }

    private func apply(_ package: ProfileTransfer.Package) {
        do {
            let preserved = try store.importTransfer(package)
            incoming = ""; importPassword = ""; preview = nil
            status = preserved == 0 ? String(localized: "Transfer imported. Your existing spaces and saved accounts were kept.")
                : String(localized: "Transfer imported. \(preserved) existing accounts were preserved.")
        } catch { self.error = error.localizedDescription }
    }
}

/// Never replace something the user copied while authentication or encryption was in progress.
@MainActor enum TransferClipboard {
    static func copy(_ text: String, to clipboard: NSPasteboard = .general, expectedChangeCount: Int) throws {
        guard clipboard.changeCount == expectedChangeCount else { throw ProfileTransfer.Failure.clipboardChanged }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        clipboard.clearContents()
        guard clipboard.writeObjects([item]) else { throw CocoaError(.fileWriteUnknown) }
    }
}
