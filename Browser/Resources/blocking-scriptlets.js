// Eclipse page fixes for ads that request rules can't reach: the ad is in the site's own JSON
// (YouTube) or switched on by the site's startup settings (Outlook). Same techniques as uBlock Origin's
// json-prune, response replacement and cosmetic filters, bundled with the app; nothing here is downloaded.
// Runs in the page world at document start, in every frame, and exits at once on other hosts.
(() => {
    const host = location.hostname;
    const youtube = /(^|\.)(youtube\.com|youtube-nocookie\.com|youtubekids\.com)$/.test(host);
    const outlook = /(^|\.)outlook\.(live|office|office365)\.com$/.test(host);
    if (!youtube && !outlook) return;

    // On until Eclipse answers (protection off, site allowed): early work on an allowed site is harmless.
    let on = true;
    const style = document.createElement("style");
    try {
        window.webkit.messageHandlers.eclipseShield.postMessage(0).then((allowed) => {
            on = allowed === true;
            if (!on) style.remove();
        });
    } catch (_) {}

    const css = youtube ? `
        #masthead-ad, ytd-ad-slot-renderer, ad-slot-renderer, ytd-in-feed-ad-layout-renderer,
        ytd-banner-promo-renderer, ytd-statement-banner-renderer, ytd-promoted-sparkles-web-renderer,
        ytd-promoted-video-renderer, ytd-compact-promoted-video-renderer, ytd-display-ad-renderer,
        ytd-action-companion-ad-renderer, ytd-companion-slot-renderer, ytd-player-legacy-desktop-watch-ads-renderer,
        ytd-search-pyv-renderer, ytd-merch-shelf-renderer, ytd-brand-video-singleton-renderer,
        ytd-engagement-panel-section-list-renderer[target-id="engagement-panel-ads"],
        ytd-rich-item-renderer:has(ytd-ad-slot-renderer), ytd-rich-section-renderer:has(ytd-statement-banner-renderer),
        ytd-reel-video-renderer:has(ytd-ad-slot-renderer), ytd-enforcement-message-view-model,
        tp-yt-paper-dialog:has(ytd-enforcement-message-view-model),
        .ytp-ad-overlay-container, .ytp-ad-image-overlay, .ytp-ad-text-overlay, .ytp-featured-product,
        .ytp-suggested-action-badge, ytm-promoted-sparkles-web-renderer, ytm-companion-ad-renderer,
        ytm-promoted-video-renderer, ytm-rich-item-renderer:has(ad-slot-renderer)
        { display: none !important; }` : `
        div[id^="owaadbar"], [data-message-ad-id],
        .customScrollBar > div[class] > div[class]:not([data-convid]):has(.fbAdLink),
        div[role="complementary"] div:has(> div:not([class]) > div[class] img[src$="/images/ads-olk-icon.png"])
        { display: none !important; }`;
    // Outlook selectors only ever name the ad itself: rules that hid "the div after the layout column"
    // or an ad bar's ancestors matched the message list once Outlook's layout moved, hiding the mail.
    style.textContent = css;
    const attach = () => (document.head || document.documentElement)?.appendChild(style);
    if (!attach()) document.addEventListener("DOMContentLoaded", attach, { once: true });
    // Outlook reads which ads to show from its startup data; flagging them shut down (as uBO's
    // trusted-rpfr does) means they never render. An empty list must stay valid JSON.
    const startupURL = /\/owa\/startupdata\.ashx/;
    const shutDown = (text) => text.replace(/"features":\[\s*(\]?)/, (_, close) =>
        '"features":["ads-shutdown-nativeAds","ads-shutdown-displayAds"' + (close ? "]" : ","));

    // YouTube's player response carries the ad schedule; without it the player has nothing to play.
    const adKeys = ["adPlacements", "adSlots", "playerAds", "adBreakHeartbeatParams"];
    const prune = (value) => {
        if (!on || !value || typeof value !== "object") return value;
        if (Array.isArray(value)) { value.forEach(prune); return value; }
        for (const target of [value, value.playerResponse]) {
            if (target && typeof target === "object") for (const key of adKeys) if (key in target) delete target[key];
        }
        return value;
    };
    const adURL = youtube ? /\/youtubei\/v1\/(player|get_watch|next|reel\/)/ : startupURL;
    const rewrite = (url, text) => !on || typeof text !== "string" || !adURL.test(url || "") ? text
        : youtube ? text.replace(/"(adPlacements|adSlots|playerAds|adBreakHeartbeatParams)"/g, '"no_ads_$1"')
        : shutDown(text);

    const parse = JSON.parse;
    if (youtube) {
        JSON.parse = new Proxy(parse, { apply: (target, self, args) => prune(Reflect.apply(target, self, args)) });
        let initial;
        Object.defineProperty(window, "ytInitialPlayerResponse", {
            configurable: true, get: () => initial, set: (value) => { initial = prune(value); },
        });
    }

    const text = Response.prototype.text;
    Response.prototype.text = new Proxy(text, {
        apply: (target, self, args) => Reflect.apply(target, self, args).then((body) => rewrite(self.url, body)),
    });
    Response.prototype.json = new Proxy(Response.prototype.json, {
        apply: (target, self, args) => adURL.test(self.url || "")
            ? Reflect.apply(text, self, []).then((body) => parse(rewrite(self.url, body))).then(prune)
            : Reflect.apply(target, self, args),
    });

    for (const name of ["responseText", "response"]) {
        const descriptor = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, name);
        if (!descriptor?.get) continue;
        Object.defineProperty(XMLHttpRequest.prototype, name, {
            ...descriptor,
            get() {
                const value = descriptor.get.call(this);
                return typeof value === "string" ? rewrite(this.responseURL, value)
                    : youtube && adURL.test(this.responseURL || "") ? prune(value) : value;
            },
        });
    }
    if (!youtube) return;

    // Fallback for ads stitched into the stream: skip when allowed, otherwise play it muted at 16×.
    let saved = null;
    setInterval(() => {
        if (!on) return;
        const player = document.querySelector(".html5-video-player");
        const video = player?.querySelector("video");
        if (!video) return;
        const dialog = document.querySelector("ytd-enforcement-message-view-model");
        if (dialog) {
            dialog.closest("tp-yt-paper-dialog")?.remove();
            document.querySelector("tp-yt-iron-overlay-backdrop")?.remove();
            if (video.paused) video.play().catch(() => {});
        }
        if (player.classList.contains("ad-showing")) {
            saved ??= { muted: video.muted, rate: video.playbackRate };
            document.querySelector(".ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button-slot button")?.click();
            video.muted = true;
            if (video.playbackRate < 16) try { video.playbackRate = 16; } catch (_) {}
        } else if (saved) {
            video.muted = saved.muted;
            video.playbackRate = saved.rate;
            saved = null;
        }
    }, 250);

})();
