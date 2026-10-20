import Foundation
import JavaScriptCore

// Runs blocking-scriptlets.js in JavaScriptCore with a minimal YouTube-like page and checks the ad pruning.
@main
struct ScriptletCheck {
    static func main() {
        let source = try! String(contentsOfFile: "Browser/Resources/blocking-scriptlets.js", encoding: .utf8)
        func page(_ hostname: String) -> JSContext {
            let context = JSContext()!
            context.exceptionHandler = { _, error in fatalError("JS error: \(error!)") }
            context.evaluateScript("""
                var window = globalThis, location = { hostname: '\(hostname)' };
                var document = { createElement: () => ({ remove() {} }), head: { appendChild: x => x },
                                 addEventListener() {}, querySelector: () => null };
                function setInterval() {}
                class Response { text() { return Promise.resolve(this.body); } json() { return Promise.resolve(JSON.parse(this.body)); } }
                class XMLHttpRequest {}
                Object.defineProperty(XMLHttpRequest.prototype, 'responseText', { configurable: true, get() { return this.raw; } });
                Object.defineProperty(XMLHttpRequest.prototype, 'response', { configurable: true, get() { return this.raw; } });
                """)
            context.evaluateScript(source)
            return context
        }
        let yt = page("www.youtube.com")
        func check(_ context: JSContext, _ expression: String, _ expected: Bool) {
            let value = context.evaluateScript(expression)!.toBool()
            if value != expected { print("FAIL: \(expression) on \(context.evaluateScript("location.hostname")!)"); exit(1) }
        }
        let ad = #"'{"adPlacements":[1],"playerResponse":{"adSlots":[2],"videoDetails":{}},"streamingData":{}}'"#
        check(yt, "(o => !('adPlacements' in o) && !('adSlots' in o.playerResponse) && 'videoDetails' in o.playerResponse)(JSON.parse(\(ad)))", true)
        check(yt, "ytInitialPlayerResponse = { playerAds: [1], adPlacements: [2], streamingData: {} }; !ytInitialPlayerResponse.playerAds && !!ytInitialPlayerResponse.streamingData", true)
        check(yt, "(x => { x.responseURL = 'https://www.youtube.com/youtubei/v1/player?k=1'; x.raw = \(ad); return !x.responseText.includes('\"adPlacements\"') })(new XMLHttpRequest())", true)
        check(yt, "(x => { x.responseURL = 'https://www.youtube.com/youtubei/v1/browse'; x.raw = '\"adSlots\"'; return x.responseText === '\"adSlots\"' })(new XMLHttpRequest())", true)
        // Outlook: ads are switched off in its startup data, JSON stays valid, other requests untouched.
        let outlook = page("outlook.live.com")
        check(outlook, "(x => { x.responseURL = 'https://outlook.live.com/owa/startupdata.ashx?app=Mail'; x.raw = '{\"features\":[]}'; return JSON.parse(x.responseText).features.includes('ads-shutdown-displayAds') })(new XMLHttpRequest())", true)
        check(outlook, "(x => { x.responseURL = 'https://outlook.live.com/owa/service.svc'; x.raw = '{\"features\":[]}'; return x.responseText === '{\"features\":[]}' })(new XMLHttpRequest())", true)
        check(outlook, "'adPlacements' in JSON.parse(\(ad))", true)
        // Other sites are untouched.
        let other = page("example.com")
        check(other, "'adPlacements' in JSON.parse(\(ad))", true)
        print("PASS: YouTube JSON/initial response/XHR pruning, Outlook ad shutdown, non-player URLs and other hosts untouched")
    }
}
