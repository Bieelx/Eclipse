import SwiftUI

/// Compact media summary; hovering or keyboard focus reveals the transport without shifting its contents.
struct MiniPlayer: View {
    @Environment(BrowserStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.roundness) private var roundness
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var hovering = false
    @FocusState private var controlsFocused: Bool
    private var expanded: Bool { hovering || controlsFocused || voiceOver }
    private var player: NowPlaying { .shared }
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        // A real (zero-height) view even with nothing playing, so the polling task keeps running.
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            if let info = player.info, let tab = player.tab(in: store), tab.id != store.selectedTab?.id {
                card(info, tab: tab)
                    // Rises from the bottom bar it sits on, instead of fading in place.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                    .onDisappear { hovering = false; controlsFocused = false }
            }
        }
        .animation(reduceMotion ? Theme.fade : Theme.motion, value: player.tabID)
        .animation(reduceMotion ? Theme.fade : Theme.motion, value: store.selectedTab?.id)
        .task {
            // One tick a second while the sidebar shows; reading a page's player is cheap.
            while !Task.isCancelled {
                await player.update(store)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func card(_ info: NowPlaying.Info, tab: BrowserTab) -> some View {
        let detailsHeight: CGFloat = info.duration > 0 ? 80 : 42
        return VStack(spacing: 0) {
            Button { store.select(tab) } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: URL(string: info.art)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ZStack {
                            Rectangle().fill(ink.opacity(0.08))
                            Image(systemName: "music.note").font(.system(size: 15, weight: .medium))
                                .foregroundStyle(ink.opacity(0.6))
                        }
                    }
                    .frame(width: 32, height: 32)
                    .clipShape(.rect(cornerRadius: 7 * roundness))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(info.artist.isEmpty ? tab.url?.host() ?? "" : info.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(ink.opacity(0.6))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, expanded ? 14 : 0) // room for the close button
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(ink)
            .help(info.title)
            .focused($controlsFocused)
            .overlay(alignment: .topTrailing) {
                // Pauses and hides the player; it comes back when that tab plays again.
                Button { withAnimation(reduceMotion ? Theme.fade : Theme.motion) { player.dismiss(store: store) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(ink.opacity(0.7))
                        .frame(width: 18, height: 18)
                        .background(ink.opacity(0.1), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help("Close Player")
                .accessibilityLabel("Close Player")
                .focused($controlsFocused)
                .offset(x: 4, y: -4)
                .opacity(expanded ? 1 : 0)
                .scaleEffect(expanded || reduceMotion ? 1 : 0.6)
                .allowsHitTesting(expanded)
            }

            // Keep full-size controls mounted; reveal their height instead of squeezing rows.
            VStack(spacing: 8) {
                if info.duration > 0 { progress(info) }

                // Equal outer columns keep transport controls centered, regardless of mute state.
                HStack(spacing: 0) {
                    Color.clear.frame(width: 28, height: 28).accessibilityHidden(true)
                    Spacer(minLength: 0)
                    control("backward.end.fill", "Previous") { player.perform(.previous, store: store) }
                    control(info.playing ? "pause.fill" : "play.fill", info.playing ? "Pause" : "Play", size: 17,
                            prominent: true) { player.perform(.toggle, store: store) }
                    control("forward.end.fill", "Next") { player.perform(.next, store: store) }
                    Spacer(minLength: 0)
                    control(tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            tab.isMuted ? "Unmute Tab" : "Mute Tab", size: 11) { store.toggleMute(tab) }
                }
            }
            .padding(.top, 10)
            .frame(height: detailsHeight, alignment: .top)
            .opacity(expanded ? 1 : 0)
            .frame(height: expanded ? detailsHeight : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 18 * roundness, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            } else {
                RoundedRectangle(cornerRadius: 18 * roundness, style: .continuous)
                    .fill(ink.opacity(0.04))
            }
        }
        .glassEffect(reduceTransparency ? .identity : .regular,
                     in: .rect(cornerRadius: 18 * roundness))
        .contentShape(.rect(cornerRadius: 18 * roundness))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0), value: expanded)
    }

    private func progress(_ info: NowPlaying.Info) -> some View {
        VStack(spacing: 2) {
            Slider(value: Binding(
                get: { max(0, min(info.duration, info.time)) },
                set: { player.perform(.seek, fraction: $0 / info.duration, store: store) }
            ), in: 0...info.duration)
            .focused($controlsFocused)
            .controlSize(.mini)
            .tint(ink.opacity(0.8))
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(Self.clock(info.time)) / \(Self.clock(info.duration))")
            HStack {
                Text(Self.clock(info.time))
                Spacer()
                Text(Self.clock(info.duration))
            }
            .monospacedDigit()
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(ink.opacity(0.6))
        }
    }

    private func control(_ symbol: String, _ label: LocalizedStringKey, size: CGFloat = 12, prominent: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                .foregroundStyle(ink)
                .frame(width: prominent ? 40 : 28, height: 32)
                .background(prominent ? ink.opacity(0.1) : .clear, in: .circle)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .focused($controlsFocused)
        .accessibilityLabel(label)
    }

    private static func clock(_ seconds: Double) -> String {
        let total = Int(seconds.isFinite ? seconds : 0)
        return total >= 3600 ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
                             : String(format: "%d:%02d", total / 60, total % 60)
    }
}
