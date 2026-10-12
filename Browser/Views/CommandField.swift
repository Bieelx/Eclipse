import SwiftUI

/// Address, search and open-tab switcher in one field. Lives in the sidebar, or floats in focus mode.
struct CommandField: View {
    @Environment(BrowserStore.self) private var store
    let floating: Bool

    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var highlighted = 0

    private var editing: Bool { store.commandMode != nil }

    private var matches: [BrowserTab] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard editing, !query.isEmpty else { return [] }
        return store.spaces.flatMap(\.allTabs).filter { tab in
            tab.id != store.selectedTab?.id &&
            (tab.displayTitle.localizedCaseInsensitiveContains(query) ||
             tab.url?.absoluteString.localizedCaseInsensitiveContains(query) == true)
        }
        .prefix(6).map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: editing ? "magnifyingglass" : "lock.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(editing || store.selectedTab?.url?.scheme == "https" ? 1 : 0)
                TextField("Search or enter address", text: $text, selection: $selection)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(submit)
                    .onKeyPress(.downArrow) { move(1) }
                    .onKeyPress(.upArrow) { move(-1) }
                    .onKeyPress(.escape) { cancel(); return .handled }
            }
            .font(.system(size: floating ? 16 : 13))
            .padding(.horizontal, 10)
            .frame(height: floating ? 44 : 32)

            if !matches.isEmpty || (editing && floating && !text.isEmpty) {
                VStack(spacing: 2) {
                    row(index: 0, icon: "arrow.right.circle", title: text, subtitle: nil)
                    ForEach(Array(matches.enumerated()), id: \.element.id) { offset, tab in
                        row(index: offset + 1, icon: "square.on.square", title: tab.displayTitle,
                            subtitle: "Switch to tab")
                            .onTapGesture { open(tab) }
                    }
                }
                .padding([.horizontal, .bottom], 6)
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: floating ? 16 : 10))
        .onAppear { if editing { beginEditing() } else { showCurrent() } }
        .onChange(of: store.commandMode) { _, mode in
            if mode == nil {
                focused = false // otherwise a later click on the field wouldn't re-arm editing
                showCurrent()
            } else {
                beginEditing()
            }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused, !editing { store.commandMode = .navigate }
            if !isFocused, editing { store.commandMode = nil }
        }
        .onChange(of: store.selectedTab?.url) { if !editing { showCurrent() } }
        .onChange(of: text) { highlighted = 0 }
    }

    private func row(index: Int, icon: String, title: String, subtitle: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(title).lineLimit(1)
            Spacer(minLength: 4)
            if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(index == highlighted ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear),
                    in: .rect(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    private func beginEditing() {
        text = store.commandMode == .newTab ? "" : (store.selectedTab?.url?.absoluteString ?? "")
        selection = TextSelection(range: text.startIndex..<text.endIndex)
        focused = true
    }

    private func showCurrent() {
        let host = store.selectedTab?.url?.host()?.replacing(/^www\./, with: "")
        text = host ?? ""
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        guard !matches.isEmpty else { return .ignored }
        highlighted = min(matches.count, max(0, highlighted + delta))
        return .handled
    }

    private func submit() {
        if highlighted > 0, matches.indices.contains(highlighted - 1) {
            open(matches[highlighted - 1])
        } else {
            store.submit(text)
        }
    }

    private func open(_ tab: BrowserTab) {
        store.select(tab)
        store.commandMode = nil
        store.focusWebView()
    }

    private func cancel() {
        store.commandMode = nil
        store.focusWebView()
    }
}
