import AppKit
import SwiftUI

/// Settings › Passkeys: locked behind Touch ID or the Mac password, like Passwords; list, details,
/// delete, and the two switches that decide whether Eclipse answers websites at all.
struct PasskeysSettingsView: View {
    @AppStorage(Passkeys.enabledKey) private var enabled = true
    @AppStorage(Passkeys.suggestKey) private var suggest = true
    @State private var unlocked = false
    @State private var passkeys: [Passkey] = []
    @State private var query = ""
    @State private var selected: Passkey?
    @State private var removing: Passkey?

    var body: some View {
        Form {
            Section {
                if unlocked || passkeys.isEmpty { list } else { lockCard }
            } header: {
                HStack {
                    Text("Saved Passkeys")
                    Spacer()
                    if unlocked { Button("Lock") { unlocked = false } }
                }
            }

            Section("Options") {
                Toggle(isOn: $enabled) {
                    Text("Use Eclipse Passkeys")
                    Text("Websites can save passkeys in Eclipse and sign you in with them.")
                }
                Toggle(isOn: $suggest) {
                    Text("Suggest in Sign-In Fields")
                    Text("Show your passkeys under the username field on sites that support it.")
                }
                .disabled(!enabled)
            }

            Section("About Passkeys") {
                PasskeyFeature(symbol: "touchid", color: .pink, title: "Touch ID instead of a password",
                               text: "Nothing to type, remember or leak in a data breach.")
                PasskeyFeature(symbol: "lock.laptopcomputer", color: .blue, title: "Kept on this Mac",
                               text: "Stored in your login keychain. Eclipse passkeys aren’t synced to iCloud or your other devices.")
                PasskeyFeature(symbol: "checkmark.shield.fill", color: .green, title: "Only for the right website",
                               text: "A passkey works only on the site that created it, so a look-alike page can’t use it.")
            }
        }
        .formStyle(.grouped)
        .task { reload() }
        .sheet(item: $selected) { passkey in
            PasskeyDetailView(passkey: passkey) { delete(passkey) }
        }
        .confirmationDialog("Delete the passkey for \(removing?.rpId ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Delete Passkey", role: .destructive) { if let removing { delete(removing) } }
        } message: {
            Text("You won’t be able to sign in with it again. Add another passkey or keep a password for the site first.")
        }
    }

    private var lockCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 40))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
            VStack(spacing: 4) {
                Text(passkeys.count == 1 ? "1 Passkey" : "\(passkeys.count) Passkeys").font(.title3.weight(.semibold))
                Text("Unlock to see and manage them.").foregroundStyle(.secondary)
            }
            Button {
                Task { unlocked = await Passwords.unlock(reason: String(localized: "show your saved passkeys")) }
            } label: {
                Label("Unlock", systemImage: "touchid").padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    @ViewBuilder private var list: some View {
        if passkeys.isEmpty {
            ContentUnavailableView {
                Label("No Passkeys Yet", systemImage: "person.badge.key")
            } description: {
                Text("When a website offers to create a passkey, Eclipse saves it here.")
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $query).textFieldStyle(.plain)
            }
            ForEach(filtered) { passkey in
                Button { selected = passkey } label: { PasskeyRow(passkey: passkey) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Copy User Name") { copy(passkey.accountName) }
                        Divider()
                        Button("Delete…", role: .destructive) { removing = passkey }
                    }
            }
            if filtered.isEmpty { Text("No matches").foregroundStyle(.secondary) }
        }
    }

    private var filtered: [Passkey] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        return passkeys.filter { p in words.allSatisfy { (p.rpId + " " + p.accountName).lowercased().contains($0) } }
    }

    private func reload() { passkeys = PasskeyStore.all() }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func delete(_ passkey: Passkey) {
        PasskeyStore.delete(passkey)
        reload()
    }
}

extension Passkey {
    /// What the user knows the account by.
    var accountName: String {
        let name = userName.isEmpty ? userDisplayName : userName
        return name.isEmpty ? String(localized: "Unnamed account") : name
    }
}

private struct PasskeyRow: View {
    let passkey: Passkey

    var body: some View {
        HStack(spacing: 12) {
            PasskeySiteIcon(host: passkey.rpId, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(passkey.rpId).fontWeight(.medium).lineLimit(1)
                Text(passkey.accountName).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(passkey.created, format: .dateTime.day().month(.abbreviated).year())
                .font(.caption).foregroundStyle(.tertiary)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}

/// One line of the "About Passkeys" section, in the white-symbol-on-colour style of System Settings.
private struct PasskeyFeature: View {
    let symbol: String
    let color: Color
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: .rect(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct PasskeyDetailView: View {
    let passkey: Passkey
    let delete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                PasskeySiteIcon(host: passkey.rpId, size: 64)
                Text(passkey.rpId).font(.title2.bold())
                Text(passkey.accountName).foregroundStyle(.secondary)
            }
            .padding(.top, 28)
            Form {
                Section {
                    LabeledContent("User Name") { Text(passkey.accountName).textSelection(.enabled) }
                    if !passkey.userDisplayName.isEmpty, passkey.userDisplayName != passkey.userName {
                        LabeledContent("Display Name") { Text(passkey.userDisplayName).textSelection(.enabled) }
                    }
                    LabeledContent("Website", value: passkey.rpId)
                }
                Section {
                    LabeledContent("Created") {
                        Text(passkey.created, format: .dateTime.day().month(.wide).year().hour().minute())
                    }
                    LabeledContent("Stored In", value: String(localized: "Login keychain on this Mac"))
                }
                Section {
                    Button("Delete Passkey…", role: .destructive) { confirming = true }
                        .frame(maxWidth: .infinity)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
        }
        .frame(width: 440, height: 500)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        .confirmationDialog("Delete the passkey for \(passkey.rpId)?", isPresented: $confirming) {
            Button("Delete Passkey", role: .destructive) {
                delete()
                dismiss()
            }
        } message: {
            Text("You won’t be able to sign in with it again. Add another passkey or keep a password for the site first.")
        }
    }
}

/// The site's icon on a rounded tile, or its initial while there's none.
struct PasskeySiteIcon: View {
    let host: String
    var size: CGFloat = 32
    @State private var image: NSImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        ZStack {
            // Icons are drawn for light backgrounds (a black GitHub mark would vanish on dark grey).
            shape.fill(image == nil ? Color(nsColor: .controlBackgroundColor) : .white)
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(size * 0.16)
            } else {
                Text(initial).font(.system(size: size * 0.45, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
        .task(id: host) {
            let url = URL(string: "https://\(host)")
            image = await Favicons.icon(for: url)
            // Another tile for the same site may be fetching it; pick up its result.
            for _ in 0..<4 where image == nil {
                try? await Task.sleep(for: .seconds(1))
                image = await Favicons.icon(for: url, fetch: false)
            }
        }
        .accessibilityHidden(true)
    }

    private var initial: String {
        let name = host.hasPrefix("www.") ? host.dropFirst(4) : Substring(host)
        return name.first.map { String($0).uppercased() } ?? "?"
    }
}

// MARK: - Prompts

/// The sheets a website's passkey request shows before Touch ID: save a new passkey, or pick one to sign in.
enum PasskeySheet {
    static func confirmSave(userName: String, rpId: String, in window: NSWindow) async -> Bool {
        let name = userName.isEmpty ? String(localized: "Unnamed account") : userName
        return await present(in: window) { finish in
            PasskeyPrompt(rpId: rpId,
                          title: String(localized: "Save a passkey for \(rpId)?"),
                          message: String(localized: "Next time, sign in with Touch ID instead of a password. The passkey stays in your login keychain on this Mac."),
                          accounts: [(name, String(localized: "New passkey"))],
                          confirm: String(localized: "Save"), finish: finish)
        } != nil
    }

    static func choose(from passkeys: [Passkey], rpId: String, in window: NSWindow) async -> Passkey? {
        await present(in: window) { finish in
            PasskeyPrompt(rpId: rpId,
                          title: String(localized: "Sign in to \(rpId)"),
                          message: passkeys.count == 1 ? String(localized: "Use your saved passkey?")
                                                       : String(localized: "Choose a passkey saved on this Mac."),
                          accounts: passkeys.map {
                              ($0.accountName, String(localized: "Created \($0.created.formatted(date: .abbreviated, time: .omitted))"))
                          },
                          confirm: String(localized: "Continue"), finish: finish)
        }.map { passkeys[$0] }
    }

    /// Shows `content` as a sheet on `window`; resolves with the chosen row, or nil when cancelled.
    private static func present(in window: NSWindow, _ content: (@escaping (Int?) -> Void) -> PasskeyPrompt) async -> Int? {
        await withCheckedContinuation { continuation in
            var sheet: NSWindow?
            let finish: (Int?) -> Void = { choice in
                guard let shown = sheet else { return }
                sheet = nil
                window.endSheet(shown)
                continuation.resume(returning: choice)
            }
            let shown = NSWindow(contentViewController: NSHostingController(rootView: content(finish)))
            sheet = shown
            window.beginSheet(shown)
        }
    }
}

private struct PasskeyPrompt: View {
    let rpId: String
    let title: String
    let message: String
    let accounts: [(name: String, detail: String)]
    let confirm: String
    let finish: (Int?) -> Void
    @State private var selection = 0

    var body: some View {
        VStack(spacing: 18) {
            PasskeySiteIcon(host: rpId, size: 56)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "person.badge.key.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Color.accentColor.gradient, in: .circle)
                        .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        .offset(x: 8, y: 8)
                }
                .padding(.top, 4)
            VStack(spacing: 6) {
                Text(title).font(.title3.bold())
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 2) {
                ForEach(accounts.indices, id: \.self) { index in
                    Button { selection = index } label: { row(index) }
                        .buttonStyle(.plain)
                        .allowsHitTesting(accounts.count > 1)
                }
            }
            .padding(4)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Button { finish(nil) } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                Button { finish(selection) } label: { Label(confirm, systemImage: "touchid").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: 360)
    }

    private func row(_ index: Int) -> some View {
        let chosen = index == selection
        return HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 26))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(chosen ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(accounts[index].name).fontWeight(.medium).lineLimit(1)
                Text(accounts[index].detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if chosen, accounts.count > 1 {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
            }
        }
        .padding(8)
        .background(chosen && accounts.count > 1 ? Color.accentColor.opacity(0.14) : .clear,
                    in: .rect(cornerRadius: 9, style: .continuous))
        .contentShape(.rect)
    }
}
