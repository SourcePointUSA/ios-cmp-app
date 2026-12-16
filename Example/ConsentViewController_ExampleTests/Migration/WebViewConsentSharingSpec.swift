//
//  WebViewConsentSharingSpec.swift
//  ConsentViewController_ExampleTests
//

@testable import ConsentViewController
import Foundation
import Nimble
import Quick
import WebKit

private class FakeHost: WebViewScriptHost {
    var currentOrigin: String?
    var evaluated: [String] = []
    var replacements: [String?] = []
    var registered: String? { replacements.last ?? nil }

    func evaluate(_ script: String) { evaluated.append(script) }
    func replaceDocumentStartScript(with script: String?) { replacements.append(script) }
}

class WebViewConsentSharingSpec: QuickSpec {
    override class func spec() {
        var host: FakeHost!
        var shouldCollect = false

        func sharing() -> WebViewConsentSharing {
            WebViewConsentSharing(shouldCollectConsent: { shouldCollect }, javaScript: { "SCRIPT()" })
        }

        beforeEach {
            host = FakeHost()
            shouldCollect = false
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
        }
    }
}
