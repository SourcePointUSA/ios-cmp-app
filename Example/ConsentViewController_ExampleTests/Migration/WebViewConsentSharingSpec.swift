//
//  WebViewConsentSharingSpec.swift
//  ConsentViewController_ExampleTests
//

// swiftlint:disable function_body_length type_body_length force_unwrapping

@testable import ConsentViewController
import Foundation
import Nimble
import Quick
import WebKit

private class FakeHost: WebViewScriptHost {
    var currentOrigin: String?
    var evaluated: [String] = []
    var replacements: [String?] = []
    /// Everything that touched the host, in order, shared with the other hosts of a spec
    var log: ((String) -> Void)?
    var registered: String? { replacements.last ?? nil }

    func evaluate(_ script: String) { evaluated.append(script) }
    func replaceDocumentStartScript(with script: String?) {
        replacements.append(script)
        log?(script == nil ? "remove" : "replace")
    }
}

class WebViewConsentSharingSpec: QuickSpec {
    override class func spec() {
        var host: FakeHost!
        var shouldCollect = false
        var token = "1"
        var scriptReads = 0
        var instance: WebViewConsentSharing!

        /// One instance per example: the registry belongs to it, so `sharing()` has to return the same one every time.
        func sharing() -> WebViewConsentSharing { instance }

        beforeEach {
            host = FakeHost()
            shouldCollect = false
            token = "1"
            scriptReads = 0
            instance = WebViewConsentSharing(
                shouldCollectConsent: { shouldCollect },
                javaScript: { scriptReads += 1; return token == "1" ? "SCRIPT()" : "SCRIPT(\(token))" }
            )
        }

        describe("WebViewConsentSharing.share") {
            context("when the app has no valid consent") {
                beforeEach {
                    shouldCollect = true
                    host.currentOrigin = "https://a.example.com"
                    sharing().share(with: host)
                }

                it("runs nothing and removes the script registered before") {
                    expect(host.evaluated).to(beEmpty())
                    expect(host.replacements.count) == 1
                    expect(host.registered).to(beNil())
                }
            }

            context("when the app has a valid consent") {
                it("runs the script in the loaded page, unguarded") {
                    host.currentOrigin = "https://a.example.com"
                    sharing().share(with: host)
                    expect(host.evaluated) == ["SCRIPT()"]
                }

                it("registers the script for the origin of the loaded page by default") {
                    host.currentOrigin = "https://a.example.com"
                    sharing().share(with: host)
                    expect(host.registered).to(contain("[\"https:\\/\\/a.example.com\"].indexOf(window.location.origin)"))
                    expect(host.registered).to(contain("SCRIPT()"))
                }

                it("registers it for the allowed origins instead of the loaded page") {
                    host.currentOrigin = "https://a.example.com"
                    sharing().share(with: host, allowedOrigins: ["https://b.example.com/", "HTTPS://c.example.com:8080"])
                    expect(host.registered).to(contain("\"https:\\/\\/b.example.com\",\"https:\\/\\/c.example.com:8080\""))
                    expect(host.registered).toNot(contain("a.example.com"))
                }

                it("registers nothing when there is no loaded page and no allowed origin, never all origins") {
                    host.currentOrigin = nil
                    sharing().share(with: host)
                    expect(host.evaluated) == ["SCRIPT()"]
                    expect(host.registered).to(beNil())
                    sharing().share(with: host, allowedOrigins: [])
                    expect(host.registered).to(beNil())
                }

                it("replaces the script of a previous call and removes it when the consent is gone") {
                    host.currentOrigin = "https://a.example.com"
                    sharing().share(with: host)
                    shouldCollect = true
                    sharing().share(with: host)
                    expect(host.replacements.count) == 2
                    expect(host.registered).to(beNil())
                }
            }
        }

        describe("WebViewConsentSharing.refresh") {
            it("replaces the script of every shared host with the consent as it is now, without running it") {
                let other = FakeHost()
                host.currentOrigin = "https://a.example.com"
                other.currentOrigin = "https://b.example.com"
                sharing().share(with: host)
                sharing().share(with: other)
                token = "2"
                scriptReads = 0
                sharing().refresh()
                expect(host.registered).to(contain("SCRIPT(2)"))
                expect(other.registered).to(contain("SCRIPT(2)"))
                expect(scriptReads) == 1
                expect(host.evaluated) == ["SCRIPT()"]
                expect(other.evaluated) == ["SCRIPT()"]
            }

            it("removes the script when the consent has to be collected again") {
                host.currentOrigin = "https://a.example.com"
                sharing().share(with: host)
                shouldCollect = true
                scriptReads = 0
                sharing().refresh()
                expect(host.registered).to(beNil())
                expect(host.replacements.count) == 2
                expect(scriptReads) == 0
            }

            it("serves the host again once the consent is back") {
                host.currentOrigin = "https://a.example.com"
                sharing().share(with: host)
                shouldCollect = true
                sharing().refresh()
                shouldCollect = false
                token = "3"
                sharing().refresh()
                expect(host.registered).to(contain("SCRIPT(3)"))
                expect(host.registered).to(contain("a.example.com"))
            }

            it("keeps the explicit origins") {
                sharing().share(with: host, allowedOrigins: ["https://b.example.com", "https://c.example.com"])
                token = "2"
                sharing().refresh()
                expect(host.registered).to(contain("\"https:\\/\\/b.example.com\",\"https:\\/\\/c.example.com\""))
            }

            it("keeps the origin the page had when it was shared, it does not follow a navigation") {
                host.currentOrigin = "https://a.example.com"
                sharing().share(with: host)
                host.currentOrigin = "https://evil.example.com"
                token = "2"
                sharing().refresh()
                expect(host.registered).to(contain("a.example.com"))
                expect(host.registered).toNot(contain("evil.example.com"))
            }

            it("never widens a host that was shared without any origin") {
                host.currentOrigin = nil
                sharing().share(with: host)
                host.currentOrigin = "https://a.example.com"
                sharing().refresh()
                expect(host.registered).to(beNil())
            }

            it("remembers a host that was shared while the consent had to be collected") {
                host.currentOrigin = "https://a.example.com"
                shouldCollect = true
                sharing().share(with: host)
                shouldCollect = false
                sharing().refresh()
                expect(host.registered).to(contain("a.example.com"))
            }

            it("a second share of the same host replaces its origins") {
                host.currentOrigin = "https://a.example.com"
                sharing().share(with: host)
                sharing().share(with: host, allowedOrigins: ["https://b.example.com"])
                sharing().refresh()
                expect(host.registered).to(contain("b.example.com"))
                expect(host.registered).toNot(contain("a.example.com"))
            }

            it("does not break when a shared web view was deallocated, and does not read the script for nothing") {
                var gone: FakeHost? = FakeHost()
                gone?.currentOrigin = "https://a.example.com"
                weak var weakGone = gone
                sharing().share(with: gone!)
                gone = nil
                expect(weakGone).to(beNil())
                scriptReads = 0
                sharing().refresh()
                sharing().removeAll()
                expect(scriptReads) == 0
            }
        }

        describe("WebViewConsentSharing.removeAll") {
            it("removes the script of every shared host, keeps them tracked and needs no consent state") {
                let other = FakeHost()
                host.currentOrigin = "https://a.example.com"
                other.currentOrigin = "https://b.example.com"
                sharing().share(with: host)
                sharing().share(with: other)
                scriptReads = 0
                sharing().removeAll()
                expect(host.registered).to(beNil())
                expect(other.registered).to(beNil())
                expect(scriptReads) == 0
                sharing().refresh()
                expect(host.registered).to(contain("a.example.com"))
                expect(other.registered).to(contain("b.example.com"))
            }
        }

        describe("WebViewConsentSharing.removeAll(thenRun:), behind SPDidomiConsentManager.clearAllData") {
            it("drops the scripts before it resets Didomi, on the main thread") {
                var events: [String] = []
                host.currentOrigin = "https://a.example.com"
                host.log = { events.append($0) }
                sharing().share(with: host)
                events = []
                sharing().removeAll(thenRun: { events.append("reset") })
                expect(events) == ["remove", "reset"]
            }

            it("keeps that order when called from another thread, once the main queue ran") {
                var events: [String] = []
                host.currentOrigin = "https://a.example.com"
                host.log = { events.append($0) }
                sharing().share(with: host)
                events = []
                let queued = sharing()
                DispatchQueue.global().async {
                    queued.removeAll(thenRun: { events.append("reset") })
                }
                expect(events).toEventually(equal(["remove", "reset"]))
            }

            it("a refresh after the clear leaves the pages without a script while the consent has to be collected") {
                host.currentOrigin = "https://a.example.com"
                sharing().share(with: host)
                shouldCollect = true
                sharing().removeAll(thenRun: {})
                sharing().refresh()
                expect(host.registered).to(beNil())
            }
        }

        describe("WebViewConsentSharing.normalized") {
            it("lowercases, drops paths' trailing slash and unmatchable entries") {
                expect(WebViewConsentSharing.normalized(["HTTPS://A.com/", " ", "null", "https://b.com"])) == ["https://a.com", "https://b.com"]
            }
        }

        describe("the guarded script") {
            /// Loads an empty page with `origin` as its base URL (no network needed) and evaluates the guarded script in it.
            func marker(afterLoadingOrigin origin: String, allowing allowed: [String], _ done: @escaping (Any?) -> Void) -> WKWebView {
                let webView = WKWebView()
                webView.loadHTMLString("<html></html>", baseURL: URL(string: origin))
                let script = WebViewConsentSharing.guarded("window.marker = location.origin;", allowedOrigins: allowed)
                func attempt() {
                    guard !webView.isLoading else { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: attempt) }
                    webView.evaluateJavaScript(script + "; window.marker") { result, _ in done(result) }
                }
                attempt()
                return webView
            }

            it("runs on an allowed origin") {
                var result: Any?
                var finished = false
                let webView = marker(afterLoadingOrigin: "https://a.example.com", allowing: ["https://a.example.com"]) { result = $0; finished = true }
                expect(finished).toEventually(beTrue(), timeout: .seconds(15))
                expect(result as? String) == "https://a.example.com"
                withExtendedLifetime(webView) {}
            }

            it("does not run on any other origin") {
                var result: Any?
                var finished = false
                let webView = marker(afterLoadingOrigin: "https://evil.example.com", allowing: ["https://a.example.com"]) { result = $0; finished = true }
                expect(finished).toEventually(beTrue(), timeout: .seconds(15))
                expect(result).to(beNil())
                withExtendedLifetime(webView) {}
            }
        }

        describe("WKWebView script registration") {
            it("replaces only the script of the SDK") {
                let webView = WKWebView()
                let controller = webView.configuration.userContentController
                controller.addUserScript(WKUserScript(source: "other()", injectionTime: .atDocumentStart, forMainFrameOnly: true))
                webView.replaceDocumentStartScript(with: "one()")
                webView.replaceDocumentStartScript(with: "two()")
                expect(controller.userScripts.map { $0.source }.sorted()) == ["other()", "two()"]
                webView.replaceDocumentStartScript(with: nil)
                expect(controller.userScripts.map { $0.source }) == ["other()"]
            }

            it("keeps the scripts of the app when the SDK refreshes or removes its own") {
                let webView = WKWebView()
                let controller = webView.configuration.userContentController
                controller.addUserScript(WKUserScript(source: "other()", injectionTime: .atDocumentStart, forMainFrameOnly: true))
                var shouldCollect = false
                let sharing = WebViewConsentSharing(shouldCollectConsent: { shouldCollect }, javaScript: { "SCRIPT()" })
                sharing.share(with: webView, allowedOrigins: ["https://a.example.com"])
                expect(controller.userScripts.count) == 2
                sharing.refresh()
                expect(controller.userScripts.count) == 2
                expect(controller.userScripts.map { $0.source }).to(contain("other()"))
                sharing.removeAll()
                expect(controller.userScripts.map { $0.source }) == ["other()"]
                shouldCollect = true
                sharing.refresh()
                expect(controller.userScripts.map { $0.source }) == ["other()"]
            }
        }
    }
}

// swiftlint:enable function_body_length type_body_length force_unwrapping
