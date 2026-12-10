import SwiftUI
import AppKit

/// Address, search and open-tab switcher in one field. Lives in the sidebar, or floats in focus mode.
struct CommandField: View {
    @Environment(BrowserStore.self) private var store
    let floating: Bool

    @FocusState private var focused: Bool
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var highlighted = 0
    @State private var showSiteSettings = false
    @State private var hovering = false
    @State private var copied = false
    @State private var suggestions: [SearchSuggestions.Suggestion] = []
    /// What `suggestions` answered; kept while typing on, so the list doesn't blink empty each key.
    @State private var suggestionsQuery = ""
    @State private var localMatches: [Library.Match] = []
    @State private var localQuery = ""
    @Environment(\.roundness) private var roundness

    /// Only one field edits at a time: the floating one or the sidebar's.
    private var editing: Bool { store.commandMode != nil && floating == store.floatsCommandField }

    private struct LocalQuery: Hashable {
        let text: String?
        let revision: Int
        let isPrivate: Bool
    }

    /// Rows under the field after the typed text itself: the best known site, the search engine's
    /// suggestions, then a few strongly matching open tabs, bookmarks and history.
    private enum Item: Identifiable {
        case tab(BrowserTab), link(Library.Match), search(SearchSuggestions.Suggestion)
        var id: String {
            switch self {
            case .tab(let tab): "tab-\(tab.id)"
            case .link(let match): "link-\(match.id)"
            case .search(let suggestion): "search-\(suggestion.text)"
            }
        }
    }

    private var matches: [Item] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard editing, query != store.selectedTab?.url?.absoluteString else { return [] }
        if query.isEmpty {
            // New tab, nothing typed yet: bookmarks and most visited sites.
            guard store.commandMode == .newTab, !store.isPrivate else { return [] }
            return localQuery == query ? localMatches.map(Item.link) : []
        }
        let words = CommandRanking.words(query)
        func ranked<T>(_ items: [T], title: (T) -> String, url: (T) -> URL?) -> [(item: T, score: Int)] {
            items.compactMap { item in CommandRanking.Page(title: title(item), url: url(item)).score(words).map { (item, $0) } }
                .sorted { $0.score > $1.score } // stable: ties keep tab order and the library's visit ranking
        }
        let selectedID = store.selectedTab?.id
        let tabs = ranked(store.spaces.flatMap(\.allTabs).filter { $0.id != selectedID && $0.url != nil },
                          title: \.displayTitle, url: \.url)
        let open = Set(tabs.compactMap(\.item.url))
        // Re-filter the last answer immediately while the indexed lookup finishes; don't blink empty per key.
        let links = ranked(store.isPrivate ? [] : localMatches.filter { !open.contains($0.url) },
                           title: \.title, url: \.url)
        // A site whose address starts with the text goes first, like the address bar's autocomplete.
        var top: [Item] = []
        if let tab = tabs.first, tab.score >= 100 { top = [.tab(tab.item)] }
        else if let link = links.first, link.score >= 100 { top = [.link(link.item)] }
        let topHost: String? = switch top.first {
        case .tab(let tab): tab.url?.host()
        case .link(let link): link.url.host()
        default: nil
        }
        let fresh = suggestionsQuery == query
        let remote = suggestions.filter { suggestion in
            if let url = suggestion.url { return url.host() != topHost }
            return fresh || suggestion.text.lowercased().hasPrefix(query.lowercased())
        }
        let restTabs = tabs.filter { tab in !top.contains { $0.id == "tab-\(tab.item.id)" } }.prefix(2).map { Item.tab($0.item) }
        let restLinks = links.filter { link in !top.contains { $0.id == "link-\(link.item.id)" } }.prefix(3).map { Item.link($0.item) }
        return top + remote.prefix(5).map(Item.search) + restTabs + restLinks
    }

    var body: some View {
        let matches = matches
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
                    Text(text.isEmpty ? String(localized: "New Tab") : text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(text.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture { store.commandMode = .navigate }
                }
                if !floating, !editing, let url = store.selectedTab?.url {
                    Button { copy(url) } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Copy Link")
                    .accessibilityLabel("Copy Link")
                    .opacity(hovering || copied ? 1 : 0)
                    .allowsHitTesting(hovering || copied)
                    .accessibilityHidden(!hovering && !copied)
                }
                if !floating, !editing, let url = store.selectedTab?.url, let reference = ExtensionStore.Reference(url.absoluteString) {
                    StoreInstallButton(url: url, reference: reference)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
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
                    .accessibilityLabel("Site Settings")
                    .popover(isPresented: $showSiteSettings, arrowEdge: .bottom) { SiteSettingsPopover(tab: tab) }
                }
            }
            .font(.system(size: floating ? 16 : 13, weight: .medium))
            .padding(.leading, floating ? 16 : 14)
            .padding(.trailing, floating ? 16 : 8)
            // A quieter rounded field distinguishes the address from toolbar buttons.
            .frame(height: floating ? 48 : 36)
            .animation(.snappy(duration: 0.2), value: editing)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }

            if !matches.isEmpty || (editing && floating && !text.isEmpty) {
                VStack(spacing: 2) {
                    if !text.isEmpty {
                        row(index: 0, icon: keywordName == nil ? "arrow.right.circle" : "magnifyingglass", title: text,
                            subtitle: keywordName.map { String(localized: "Search \($0)") })
                    }
                    ForEach(Array(matches.enumerated()), id: \.element.id) { offset, item in
                        switch item {
                        case .tab(let tab):
                            row(index: offset + 1, icon: "square.on.square", title: tab.displayTitle,
                                subtitle: String(localized: "Switch to tab"))
                                .onTapGesture { open(item) }
                        case .link(let match):
                            row(index: offset + 1, icon: match.kind == .bookmark ? "bookmark" : "clock",
                                title: match.title.isEmpty ? match.url.absoluteString : match.title,
                                subtitle: match.url.host()?.replacing(/^www\./, with: ""))
                                .onTapGesture { open(item) }
                        case .search(let suggestion):
                            if let url = suggestion.url {
                                row(index: offset + 1, icon: "globe", title: suggestion.title ?? url.host() ?? suggestion.text,
                                    subtitle: url.host()?.replacing(/^www\./, with: ""))
                                    .onTapGesture { open(item) }
                            } else {
                                row(index: offset + 1, icon: "magnifyingglass", title: suggestion.text, subtitle: nil)
                                    .onTapGesture { open(item) }
                            }
                        }
                    }
                }
                .padding([.horizontal, .bottom], 6)
            }
        }
        .background(.regularMaterial, in: .rect(cornerRadius: (floating ? 24 : 18) * roundness))
        .overlay {
            RoundedRectangle(cornerRadius: (floating ? 24 : 18) * roundness)
                .strokeBorder(.primary.opacity(editing ? 0.16 : hovering ? 0.10 : 0.05), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(floating ? 0.16 : 0), radius: 20, y: 8)
        // Same width as the Essentials tiles below it.
        .onAppear { if editing { beginEditing() } else { showCurrent() } }
        .onChange(of: store.commandMode) { _, mode in
            if editing {
                beginEditing()
            } else {
                focused = false // otherwise a later click on the field wouldn't re-arm editing
                showCurrent()
            }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused, editing { store.commandMode = nil }
        }
        .onChange(of: store.selectedTab?.url) { if !editing { showCurrent() } }
        .onChange(of: text) { highlighted = 0 }
        .task(id: LocalQuery(text: editing ? text : nil,
                             revision: editing && !store.isPrivate ? Library.shared.searchRevision : 0,
                             isPrivate: store.isPrivate)) {
            guard editing else { localMatches = []; return }
            let query = text.trimmingCharacters(in: .whitespaces)
            if store.isPrivate {
                localMatches = []
            } else {
                let list = await Library.shared.search(query, limit: query.isEmpty ? 6 : 30)
                guard !Task.isCancelled else { return }
                localMatches = list
                localQuery = query
            }
        }
        .task(id: editing ? text : nil) {
            let query = text.trimmingCharacters(in: .whitespaces)
            // Debounced: only once typing pauses, and never in private windows. Earlier answers stay
            // while the text still extends them; `matches` drops the ones that no longer fit.
            guard editing, !store.isPrivate, !query.isEmpty else { suggestions = []; suggestionsQuery = ""; return }
            if !text.lowercased().hasPrefix(suggestionsQuery.lowercased()) { suggestions = [] }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let list = await SearchSuggestions.fetch(query)
            if !Task.isCancelled { suggestions = list; suggestionsQuery = query }
        }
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
        text = store.commandMode == .newTab ? "" : store.selectedTab?.url?.absoluteString ?? ""
        selection = TextSelection(range: text.startIndex..<text.endIndex)
        // The field is created by this same state change; focus it once it exists.
        DispatchQueue.main.async { focused = true }
    }

    private func showCurrent() {
        let host = store.selectedTab?.url?.host()?.replacing(/^www\./, with: "")
        text = host ?? ""
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        let count = matches.count
        guard count > 0 else { return .ignored }
        highlighted = min(count, max(0, highlighted + delta))
        return .handled
    }

    private var keywordName: String? {
        let first = text.split(separator: " ", maxSplits: 1)
        guard first.count == 2 else { return nil }
        return AddressInput.keywords.first { $0.keyword == first[0].lowercased() }?.name
    }

    private func submit() {
        let items = matches
        if highlighted > 0, items.indices.contains(highlighted - 1) {
            open(items[highlighted - 1])
        } else {
            store.submit(text)
        }
    }

    private func open(_ item: Item) {
        switch item {
        case .tab(let tab):
            store.select(tab)
            store.commandMode = nil
            store.focusWebView()
        case .link(let match):
            store.submit(match.url.absoluteString)
        case .search(let suggestion):
            store.submit(suggestion.url?.absoluteString ?? suggestion.text)
        }
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            copied = false
        }
    }

    private func cancel() {
        store.commandMode = nil
        store.focusWebView()
    }
}

/// On a Chrome Web Store or Firefox Add-ons page: installs that extension into Eclipse.
private struct StoreInstallButton: View {
    let url: URL
    let reference: ExtensionStore.Reference

    var body: some View {
        let manager = ExtensionManager.shared
        // Chrome IDs match installed ones; Firefox slugs don't, so those always offer to (re)install.
        let installed = if case .chrome(let id) = reference { manager.extensions.contains { $0.id == id } } else { false }
        Button {
            Task { await manager.install(url.absoluteString) }
        } label: {
            Group {
                if manager.busy != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: installed ? "checkmark" : "puzzlepiece.extension")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(installed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(installed || manager.busy != nil)
        .help(installed ? "Installed in Eclipse" : "Add to Eclipse")
        .accessibilityLabel(installed ? "Installed in Eclipse" : "Add to Eclipse")
    }
}
