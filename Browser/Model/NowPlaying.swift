import Foundation
import Observation
import WebKit

/// What a music or video site in another tab is playing, for the sidebar's mini player (like Zen's).
/// Calls don't count: Teams or Meet also "play media" but aren't something to control here.
@Observable
final class NowPlaying {
    static let shared = NowPlaying()

    struct Info: Decodable, Equatable {
        var title: String
        var artist: String
        var art: String
        var time: Double
        var duration: Double
        var playing: Bool
    }

    private(set) var tabID: UUID?
    private(set) var info: Info?
    /// Closed with the player's X: stays hidden until that tab plays again (after the pause lands).
    private var dismissed: (id: UUID, at: Date)?

    static let mediaSites = ["youtube.com", "music.youtube.com", "open.spotify.com", "soundcloud.com", "deezer.com",
                             "music.apple.com", "tidal.com", "music.amazon.com", "twitch.tv", "vimeo.com",
                             "bandcamp.com", "mixcloud.com", "pandora.com", "audiomack.com", "nebula.tv",
                             "netflix.com", "primevideo.com", "disneyplus.com", "max.com", "globoplay.globo.com"]

    static func isMediaSite(_ url: URL?) -> Bool {
        guard let host = SitePermissions.host(of: url) else { return false }
        #if DEBUG
        if ProcessInfo.processInfo.environment["BROWSER_MEDIA_HOST"] == host { return true } // checks use a local page
        #endif
        return mediaSites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func tab(in store: BrowserStore) -> BrowserTab? {
        tabID.flatMap { id in store.spaces.lazy.flatMap(\.allTabs).first { $0.id == id } }
    }

    /// Follows the media tab that played last; keeps it (paused) until it is unloaded or leaves the site.
    func update(_ store: BrowserStore) async {
        if let dismissed, let tab = store.spaces.lazy.flatMap(\.allTabs).first(where: { $0.id == dismissed.id }),
           tab.isPlayingMedia, Date().timeIntervalSince(dismissed.at) > 2 { self.dismissed = nil }
        // Known media sites, plus any other page making sound (courses, streams); never calls.
        let tabs = store.spaces.flatMap(\.allTabs).filter {
            $0.isLoaded && $0.id != dismissed?.id
                && (Self.isMediaSite($0.url) || $0.id == tabID || ($0.isAudible && !$0.isMeetingSite))
        }
        let current = tabs.first { $0.id == tabID }
        let tab = tabs.first { $0.isPlayingMedia && $0.id != tabID } ?? current ?? tabs.first(where: \.isPlayingMedia)
        guard let tab, let webView = tab.webView else { tabID = nil; info = nil; return }
        let json = (try? await webView.evaluateJavaScript(Self.read, in: nil, contentWorld: .defaultClient)) as? String
        guard let info = json.flatMap({ try? JSONDecoder().decode(Info.self, from: Data($0.utf8)) }) else { tabID = nil; self.info = nil; return }
        // A media site that never played anything isn't worth a player.
        guard info.playing || tab.id == tabID else { tabID = nil; self.info = nil; return }
        tabID = tab.id
        if self.info != info { self.info = info }
    }

    enum Action: String { case toggle, next, previous, seek, pause }

    /// The player's X: pauses and hides it.
    func dismiss(store: BrowserStore) {
        guard let id = tabID else { return }
        perform(.pause, store: store)
        dismissed = (id, Date())
        tabID = nil
        info = nil
    }

    func perform(_ action: Action, fraction: Double = 0, store: BrowserStore) {
        guard let webView = tab(in: store)?.webView else { return }
        Task {
            _ = try? await webView.callAsyncJavaScript(Self.control, arguments: ["action": action.rawValue, "fraction": fraction],
                                                       in: nil, contentWorld: .defaultClient)
            await update(store)
        }
    }

    /// Media Session metadata where the site provides it, the playing <video>/<audio> for time, and
    /// Spotify's own controls (its audio element isn't in the page).
    private static let read = """
        (() => {
          const m = navigator.mediaSession && navigator.mediaSession.metadata;
          const media = [...document.querySelectorAll('video, audio')];
          const v = media.find(e => !e.paused) || media.find(e => e.duration > 0) || null;
          const text = s => document.querySelector(s)?.textContent?.trim() || '';
          const clock = t => t.split(':').map(Number).reduce((a, b) => a * 60 + b, 0);
          let time = v ? v.currentTime : 0, duration = v && isFinite(v.duration) ? v.duration : 0, playing = v ? !v.paused : false;
          if (location.host === 'open.spotify.com') {
            const pos = text('[data-testid="playback-position"]'), dur = text('[data-testid="playback-duration"]');
            if (pos) time = clock(pos);
            if (dur) duration = clock(dur);
            const button = document.querySelector('[data-testid="control-button-playpause"]');
            if (button) playing = /pause|pausar/i.test(button.getAttribute('aria-label') || '');
          }
          const art = m && m.artwork && m.artwork.length ? m.artwork[m.artwork.length - 1].src : '';
          return JSON.stringify({ title: (m && m.title) || document.title, artist: (m && m.artist) || '', art, time, duration, playing });
        })()
        """

    private static let control = """
        const click = s => { const b = document.querySelector(s); if (b) { b.click(); return true; } return false; };
        const media = [...document.querySelectorAll('video, audio')];
        const v = media.find(e => !e.paused) || media.find(e => e.duration > 0);
        if (action === 'pause') {
          const button = document.querySelector('[data-testid="control-button-playpause"]');
          if (button && /pause|pausar/i.test(button.getAttribute('aria-label') || '')) button.click();
          media.forEach(e => e.pause());
        } else if (action === 'toggle') {
          if (click('[data-testid="control-button-playpause"]') || (location.host === 'music.youtube.com' && click('#play-pause-button'))) return;
          if (v) { v.paused ? v.play() : v.pause(); }
        } else if (action === 'next') {
          if (!(click('[data-testid="control-button-skip-forward"]') || click('.ytp-next-button') || click('.next-button')) && v) v.currentTime = Math.min(v.duration, v.currentTime + 10);
        } else if (action === 'previous') {
          if (!(click('[data-testid="control-button-skip-back"]') || click('.ytp-prev-button:not([aria-disabled="true"])') || click('.previous-button')) && v) v.currentTime = Math.max(0, v.currentTime - 10);
        } else if (action === 'seek' && v && isFinite(v.duration)) {
          v.currentTime = fraction * v.duration;
        }
        """
}
