//
//  WebViewExtensions.swift
//  ConsentViewController
//
//  Created by Andre Herculano on 13.11.20.
//
// swiftlint:disable line_length

import Foundation
import WebKit
import Didomi

@objc public extension WKWebView {
    struct PreloadConsentsPayload: Encodable {
        let name = "sp.loadConsent"
        let consent: SPWebConsents
    }

    private func preloadScript(
        with payload: String,
        readyEventName: String = "sp.readyForConsent"
    ) -> String {
        """
        window.postMessage(\(payload), "*")
        window.addEventListener('message', (event) => {
            if(event && event.data && event.data.name === "\(readyEventName)") {
                window.postMessage(\(payload), "*")
            }
        })
        """
    }

    func setFontScale(_ scale: Float) {
        evaluateJavaScript("document.documentElement.style.setProperty('--font-scale', \(scale))")
    }

    /// Shares the consent of the app with the web page of this web view, through Didomi, so the page does not ask the user again.
    ///
    /// The page has to run the **Didomi Web SDK** (a web property migrated to Didomi). Pages that still run Sourcepoint's
    /// web SDK do not get the consent. Call it after `SPDidomiConsentManager` has a consent (e.g. in `onSPFinished`) and for every
    /// web view you create: nothing survives a process restart. The SDK keeps the web views it shared with in step with the
    /// consent of the app afterwards (the script for later pages is dropped on `clearAllData()` or when the consent has to be
    /// collected again, and refreshed when the consent changes). A page that is already loaded keeps what the Web SDK stored itself.
    ///
    /// * The script of `Didomi.shared.getJavaScriptForWebView()` runs in the page that is loaded and is also registered to run
    ///   at document start of every later page of the **same origin**, before the scripts of the page run.
    ///   Use `preloadConsent(allowedOrigins:)` for other origins, or when no page is loaded yet.
    /// * Nothing is shared while the app has no valid consent.
    /// * It can be called from any thread. It waits for Didomi to be ready.
    func preloadConsent() {
        shareConsent(allowedOrigins: nil)
    }

    /// Same as `preloadConsent()`, with the origins (`scheme://host[:port]`, no path) whose pages get the consent at document start.
    /// The consent is never handed to an origin that is not listed.
    @objc(preloadConsentWithAllowedOrigins:)
    func preloadConsent(allowedOrigins: Set<String>) {
        shareConsent(allowedOrigins: allowedOrigins)
    }

    private func shareConsent(allowedOrigins: Set<String>?) {
        Didomi.shared.onReady { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                WebViewConsentSharing.shared.share(with: self, allowedOrigins: allowedOrigins)
            }
        }
    }

    /// Injects Sourcepoint's user data into the webview.
    ///
    /// With `SPDidomiConsentManager` the argument is not used: the consent is read from Didomi and this is the same as `preloadConsent()`.
    /// With the legacy `SPConsentManager` it keeps injecting `sp.loadConsent` for Sourcepoint's web SDK, as before.
    /// Make sure the page loads the web SDK that matches your SDK and check the discussion of `preloadConsent()`.
    @available(*, deprecated, message: "Use preloadConsent() instead. With SPDidomiConsentManager the argument is ignored, the consent is read from Didomi.")
    func preloadConsent(from consents: SPUserData) {
        let web = consents.webConsents
        guard [web.gdpr, web.ccpa, web.usnat].contains(where: { $0?.webConsentPayload != nil }) else {
            preloadConsent()
            return
        }
        guard
            let consentsData = try? JSONEncoder().encode(PreloadConsentsPayload(consent: web)),
            let payload = String(data: consentsData, encoding: .utf8) else {
            return
        }

        configuration.userContentController.addUserScript(WKUserScript(
            source: preloadScript(with: payload),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        evaluateJavaScript(preloadScript(with: payload))
    }

    // MARK: Deprecated
    /// Reads the value of the cookie authId
    @available(*, deprecated, message: "This method relies on a legacy way of sharing consent with the webview and will not work on newer versions. You should use preloadConsent() instead.")
    func getAuthId(handler: @escaping (_ authId: String?, _ error: Error?) -> Void) {
        getCookie("authId", handler)
    }

    /// Injects the cookie `authId` in the webview before loading its content.
    /// SourcePoint's web SDK reads the `authId` cookie and set everything up in the webview context.
    @available(*, deprecated, message: "This method relies on a legacy way of sharing consent with the webview and will not work on newer versions. You should use preloadConsent() instead.")
    func setConsentFor(authId: String) {
        setCookie("authId", authId)
    }

    /// Injects the cookie `authId` in the webview before loading its content.
    /// SourcePoint's web SDK reads the `authId` cookie and set everything up in the webview context.
    private func setCookie(_ name: String, _ value: String) {
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.cookie='\(name)=\(value)'",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
    }

    private func getCookiesString(_ handler: @escaping (_ cookies: String?, _ error: Error?) -> Void) {
        evaluateJavaScript("document.cookie") { result, error in
            if error == nil, let cookies = result as? String {
                handler(cookies, nil)
            } else {
                handler(nil, error)
            }
        }
    }

    private func getCookies(_ handler: @escaping (_ cookies: [String: String], _ error: Error?) -> Void) {
        getCookiesString { cookies, error in
            if let cookies = cookies, !cookies.isEmpty {
                handler(cookies
                    .components(separatedBy: "; ")
                    .compactMap { $0.components(separatedBy: "=") }
                    .reduce(into: [String: String]()) { all, pair in
                        all[pair[0]] = pair[1]
                    }, nil)
            } else {
                handler([:], error)
            }
        }
    }

    private func getCookie(_ name: String, _ handler: @escaping (_ authId: String?, _ error: Error?) -> Void) {
        getCookies { handler($0[name, default: ""], $1) }
    }
}

private var sharedConsentScriptKey: UInt8 = 0

extension WKWebView: WebViewScriptHost {
    var currentOrigin: String? {
        guard let url = url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
        return "\(scheme)://\(host)" + (url.port.map { ":\($0)" } ?? "")
    }

    func evaluate(_ script: String) {
        evaluateJavaScript(script)
    }

    /// `WKUserContentController` can only remove all its scripts, so the ones of the app are put back.
    func replaceDocumentStartScript(with source: String?) {
        let controller = configuration.userContentController
        let previous = objc_getAssociatedObject(self, &sharedConsentScriptKey) as? WKUserScript
        if let previous = previous {
            let others = controller.userScripts.filter { $0 !== previous }
            controller.removeAllUserScripts()
            others.forEach(controller.addUserScript)
        }
        let script = source.map { WKUserScript(source: $0, injectionTime: .atDocumentStart, forMainFrameOnly: true) }
        if let script = script { controller.addUserScript(script) }
        objc_setAssociatedObject(self, &sharedConsentScriptKey, script, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
}

// swiftlint:enable line_length
