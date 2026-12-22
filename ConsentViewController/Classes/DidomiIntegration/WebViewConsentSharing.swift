//
//  WebViewConsentSharing.swift
//  ConsentViewController
//
//  Shares the consent Didomi holds in the app with the Didomi Web SDK of a web page.
//  https://developers.didomi.io/cmp/mobile-sdk/share-consent-with-webviews
//

import Foundation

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
struct WebViewConsentSharing {
    /// `true` while the app has no valid consent (`Didomi.shared.shouldConsentBeCollected()`).
    let shouldCollectConsent: () -> Bool
    /// The script of `Didomi.shared.getJavaScriptForWebView()`.
    let javaScript: () -> String

    /// - Parameter allowedOrigins: the origins whose pages get the consent at document start. `nil` means the origin of
    ///   the page that is loaded.
    func share(with host: WebViewScriptHost, allowedOrigins: Set<String>? = nil) {
        // The script hides the Didomi Web SDK notice and sets the user status. Without a choice from the user in the app
        // that would leave the web user unasked, so nothing is shared and what an earlier call registered is removed.
        guard !shouldCollectConsent() else {
            host.replaceDocumentStartScript(with: nil)
            return
        }
        let script = javaScript()
        host.evaluate(script)
        let origins = Self.normalized(allowedOrigins ?? host.currentOrigin.map { [$0] } ?? [])
        host.replaceDocumentStartScript(with: origins.isEmpty ? nil : Self.guarded(script, allowedOrigins: origins))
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
}
