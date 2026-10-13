import SwiftUI

/// Address, search and open-tab switcher in one field. Lives in the sidebar, or floats in focus mode.
struct CommandField: View {
    @Environment(BrowserStore.self) private var store
    let floating: Bool

    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var highlighted = 0
    @State private var showSiteSettings = false
    @Environment(\.roundness) private var roundness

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
                if editing || floating {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: floating ? 14 : 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
                if editing {
                    TextField("Search or type a URL", text: $text, selection: $selection)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit(submit)
                        .onKeyPress(.downArrow) { move(1) }
                        .onKeyPress(.upArrow) { move(-1) }
                        .onKeyPress(.escape) { cancel(); return .handled }
                } else {
                    // Plain text until clicked, so the window never auto-focuses the sidebar field.
                    Text(text.isEmpty ? "New Tab" : text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(text.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { store.commandMode = .navigate }
                }
                if !floating, !editing {
                    // Extension buttons ride in the address pill, like Arc's URL bar.
                    ExtensionActionsView(iconSize: 14, spacing: 0)
                }
                if !floating, !editing, let tab = store.selectedTab, tab.url != nil {
                    Button { showSiteSettings.toggle() } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Site Settings")
                    .popover(isPresented: $showSiteSettings, arrowEdge: .bottom) { SiteSettingsPopover(tab: tab) }
                }
            }
            .font(.system(size: floating ? 16 : 13, weight: .medium))
            .padding(.leading, floating ? 16 : 12)
            .padding(.trailing, floating ? 16 : 6)
            .frame(height: floating ? 48 : 36)
            .animation(.snappy(duration: 0.2), value: editing)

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
        .glassEffect(.regular, in: .rect(cornerRadius: (floating ? 24 : 18) * roundness, style: .continuous))
        .padding(.trailing, floating ? 0 : 6)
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
        text = store.selectedTab?.url?.absoluteString ?? ""
        selection = TextSelection(range: text.startIndex..<text.endIndex)
        // The field is created by this same state change; focus it once it exists.
        DispatchQueue.main.async { focused = true }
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
