import SwiftUI

/// Settings › Passwords: locked behind Touch ID or the Mac password; search, copy, two-factor codes,
/// edit, import.
struct PasswordsSettingsView: View {
    @Environment(BrowserStore.self) private var store
    @State private var unlocked = false
    @State private var query = ""
    @State private var editing: Credential?
    private var passwords: Passwords { .shared }

    var body: some View {
        Form {
            if !unlocked {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.fill").font(.system(size: 30)).foregroundStyle(.secondary)
                        Text("\(passwords.credentials.count) saved passwords")
                        Button("Unlock…") { Task { unlocked = await Passwords.unlock(reason: String(localized: "show your saved passwords")) } }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            } else {
                Section {
                    TextField("Search", text: $query)
                    ForEach(filtered) { credential in
                        CredentialRow(credential: credential) { editing = credential }
                    }
                    if filtered.isEmpty {
                        Text(query.isEmpty ? "No passwords yet. Sign in to a site, or import them." : "No matches")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack {
                        Text("Saved")
                        Spacer()
                        Button("Add…") { editing = Credential(host: "", username: "", password: "") }
                        Button("Lock") { unlocked = false }
                    }
                }
            }

            Section("Import") {
                LabeledContent("From Apple Passwords, Safari, Chrome or Firefox") {
                    Button("Import CSV…") { store.importPasswords() }
                }
                Text("In the Passwords app choose File › Export All Passwords to File, then import that file here and delete it. Two-factor codes come along.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if !passwords.neverSave.isEmpty {
                Section("Never Saved For") {
                    ForEach(passwords.neverSave.sorted(), id: \.self) { host in
                        LabeledContent(host) { Button("Remove") { passwords.allowSaving(host) } }
                    }
                }
            }

            Section {
                Text("Passwords are encrypted with Eclipse’s key in your login keychain and only filled when you pick an account under a login field, on secure (https) pages.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { CredentialEditor(credential: $0) }
    }

    private var filtered: [Credential] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return passwords.credentials
            .filter { c in words.allSatisfy { (c.host + " " + c.username).lowercased().contains($0) } }
            .sorted { ($0.host, $0.username) < ($1.host, $1.username) }
    }
}

private struct CredentialRow: View {
    let credential: Credential
    let edit: () -> Void
    @State private var revealed = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(credential.host).lineLimit(1)
                Text(credential.username.isEmpty ? String(localized: "No username") : credential.username)
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if revealed {
                Text(credential.password).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).lineLimit(1)
            }
            if let otp = credential.otp, let totp = TOTP(otp) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Button(totp.code(at: context.date)) { copy(totp.code()) }
                        .font(.system(size: 12, design: .monospaced))
                        .help("Two-factor code (\(totp.remaining(at: context.date)) s). Click to copy.")
                }
            }
            Menu {
                Button(revealed ? "Hide Password" : "Show Password") { revealed.toggle() }
                Button("Copy Password") { copy(credential.password) }
                Button("Copy Username") { copy(credential.username) }
                Divider()
                Button("Edit…", action: edit)
                Button("Delete", role: .destructive) { Passwords.shared.delete(credential) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct CredentialEditor: View {
    @State var credential: Credential
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            TextField("Website", text: $credential.host, prompt: Text(verbatim: "example.com"))
            TextField("Username", text: $credential.username)
            SecureField("Password", text: $credential.password)
            TextField("Two-factor setup URL (optional)", text: Binding(get: { credential.otp ?? "" },
                                                                        set: { credential.otp = $0.isEmpty ? nil : $0 }),
                      prompt: Text(verbatim: "otpauth://totp/…"))
            if let otp = credential.otp, TOTP(otp) == nil {
                Text("That isn't a valid otpauth:// URL.").font(.footnote).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    credential.host = Self.host(credential.host)
                    Passwords.shared.update(credential)
                    dismiss()
                }
                .disabled(Self.host(credential.host).isEmpty || credential.password.isEmpty)
            }
        }
    }

    /// Accepts "example.com" or a full URL.
    private static func host(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        return URL(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)?.host() ?? ""
    }
}
