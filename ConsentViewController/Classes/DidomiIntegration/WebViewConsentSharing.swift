//
//  WebViewConsentSharing.swift
//  ConsentViewController
//
//  Shares the consent Didomi holds in the app with the Didomi Web SDK of a web page.
//  https://developers.didomi.io/cmp/mobile-sdk/share-consent-with-webviews
//

import Foundation
import Didomi

/// What `WebViewConsentSharing` needs from a web view. `WKWebView` is the production implementation
/// (see `SPWebViewExtensions.swift`); the specs use a fake.
protocol WebViewScriptHost: AnyObject {
    /// Origin (`scheme://host[:port]`) of the page that is loaded, `nil` if there is none.
    var currentOrigin: String? { get }
    /// Runs `script` in the page that is loaded.
    func evaluate(_ script: String)
    /// Registers `script` to run at document start of the pages the web view loads from now on, replacing the script a
    /// previous call registered. `nil` only removes the previous one.
    func replaceDocumentStartScript(with script: String?)
}

/// Core of `WKWebView.preloadConsent()`, kept apart from `Didomi.shared` and `WKWebView` so it can be tested.
///
/// Remembers (weakly) every web view it shared with, with the origins that were resolved at that time, so the script of
/// those web views can follow the consent of the app: `refresh()` when it changes, `removeAll()` when it is cleared.
///
/// Main thread only: `share`, `refresh` and `removeAll` read and write the registry and the web views without a lock.
final class WebViewConsentSharing {
    /// The instance behind `WKWebView.preloadConsent()`. `SPDidomiConsentManager` reaches the registry through it.
    static let shared = WebViewConsentSharing(
        shouldCollectConsent: { Didomi.shared.shouldConsentBeCollected() },
        javaScript: { Didomi.shared.getJavaScriptForWebView() }
    )

    /// `true` while the app has no valid consent (`Didomi.shared.shouldConsentBeCollected()`).
    let shouldCollectConsent: () -> Bool
    /// The script of `Didomi.shared.getJavaScriptForWebView()`.
    let javaScript: () -> String

    /// The normalized origins each web view was shared with. Weak keys: a web view that is deallocated is forgotten.
    private let shared = NSMapTable<AnyObject, NSArray>.weakToStrongObjects()

    init(shouldCollectConsent: @escaping () -> Bool, javaScript: @escaping () -> String) {
        self.shouldCollectConsent = shouldCollectConsent
        self.javaScript = javaScript
    }

    /// Origins as `window.location.origin` serializes them: lowercase, no path and no trailing slash. Entries that can
    /// never match (empty, opaque `null`) are dropped.
    static func normalized(_ origins: Set<String>) -> [String] {
        Set(origins.compactMap { origin -> String? in
            var value = origin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            while value.hasSuffix("/") { value.removeLast() }
            return value.isEmpty || value == "null" ? nil : value
        }).sorted()
    }

    /// `WKUserScript` cannot be scoped to origins, so the script checks the origin itself. The script carries the consent
    /// token and the user id: it must never run on an origin the client did not list.
    static func guarded(_ script: String, allowedOrigins: [String]) -> String {
        let origins = (try? JSONSerialization.data(withJSONObject: allowedOrigins)).flatMap {
            String(data: $0, encoding: .utf8)
        } ?? "[]"
        return """
        (function () {
            if (\(origins).indexOf(window.location.origin) === -1) { return; }
            \(script)
        })();
        """
    }

    private static func registered(_ script: String, origins: [String]) -> String? {
        origins.isEmpty ? nil : guarded(script, allowedOrigins: origins)
    }

    /// - Parameter allowedOrigins: the origins whose pages get the consent at document start. `nil` means the origin of
    ///   the page that is loaded now: it is resolved here and kept, so a web view that navigates elsewhere later never hands
    ///   the consent to the site it is on then.
    func share(with host: WebViewScriptHost, allowedOrigins: Set<String>? = nil) {
        let origins = Self.normalized(allowedOrigins ?? host.currentOrigin.map { [$0] } ?? [])
        shared.setObject(origins as NSArray, forKey: host)
        // The script hides the Didomi Web SDK notice and sets the user status. Without a choice from the user in the app
        // that would leave the web user unasked, so nothing is shared and what an earlier call registered is removed.
        guard !shouldCollectConsent() else {
            host.replaceDocumentStartScript(with: nil)
            return
        }
        let script = javaScript()
        host.evaluate(script)
        host.replaceDocumentStartScript(with: Self.registered(script, origins: origins))
    }

    /// Brings the script of every web view that was shared with in step with the consent of the app: dropped when the
    /// consent has to be collected again, regenerated (once) when it changed. Keeps the origins resolved by `share`, it never
    /// widens them. The page that is displayed is not touched: it keeps what the Web SDK stored itself.
    /// Needs Didomi to be ready.
    func refresh() {
        let hosts = trackedHosts()
        guard !hosts.isEmpty else { return }
        guard !shouldCollectConsent() else {
            hosts.forEach { $0.host.replaceDocumentStartScript(with: nil) }
            return
        }
        let script = javaScript()
        hosts.forEach { $0.host.replaceDocumentStartScript(with: Self.registered(script, origins: $0.origins)) }
    }

    /// Stops running the script on the pages every tracked web view loads from now on. They stay tracked, so `refresh()`
    /// can serve them again. Does not need Didomi.
    func removeAll() {
        trackedHosts().forEach { $0.host.replaceDocumentStartScript(with: nil) }
    }

    /// `removeAll()` followed by `action` (the reset of Didomi), callable from any thread. Pages that web views load later must
    /// not get the choice that is being wiped, so the scripts go first. On main both happen right now; from another thread both
    /// are queued on main, in this order, so the order is the same everywhere and the reset stays in line with the other work of
    /// the main queue (a `loadMessage` that follows hops to main and runs after it). `main.sync` is avoided: it could deadlock
    /// with a caller that holds something main waits for.
    func removeAll(thenRun action: @escaping () -> Void) {
        let work = { [self] in
            removeAll()
            action()
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private func trackedHosts() -> [(host: WebViewScriptHost, origins: [String])] {
        shared.keyEnumerator().allObjects.compactMap { key in
            guard let host = key as? WebViewScriptHost, let origins = shared.object(forKey: host) as? [String] else { return nil }
            return (host, origins)
        }
    }
}
