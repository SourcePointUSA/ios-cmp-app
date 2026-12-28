//
//  WebConsentTransferUITests.swift
//  SPGDPRExampleAppUITests
//
//  Shares the consent given in the app with a web view that runs the Didomi Web SDK (`WKWebView.preloadConsent`).
//
//  Needs network: the Didomi Web SDK and the config of the property are loaded from the Didomi CDN. The page logs what the
//  Web SDK sees in a `<pre>`, that is what the test reads.
//

import XCTest

final class WebConsentTransferUITests: XCTestCase {
    private let timeout: TimeInterval = 30
    private var app: ExampleApp!

    override func setUp() {
        continueAfterFailure = false
        app = ExampleApp()
        // A clean launch also resets the web data of the app (`-cleanAppsData`). The entry point is opened before any
        // notice, so the notice of the main screen does not cover it.
        app.launchArguments = ["-cleanAppsData", "-skipInitialLoadMessage", "-campaign=gdpr"]
        app.launch()
    }

    override func tearDown() {
        app.terminate()
    }

    func test_the_consent_of_the_app_reaches_the_pages_of_the_web_view_through_didomi() {
        tap(app.buttons["webConsentOpenButton"])
        // Starts from no consent in the app (and in the SDK)
        tap(app.buttons["webConsentClearButton"])

        // The page runs the Web SDK as a web property: it knows nothing about the app
        waitForPageText("didomi ready")
        assertPageText("purposes=[]")
        assertPageText("vendors=0")

        // The user gives consent in the app
        showNoticeFromRefresh()
        tap(app.notice.acceptButton)
        waitForEnabled(app.buttons["webConsentTransferButton"])
        tap(app.buttons["webConsentTransferButton"])

        // A page of the same origin loaded after the call gets the consent before its scripts run
        tap(app.links["Next page"])
        waitForPageText("/page2")
        waitForPageText("vendors=")
        assertNoPageText("vendors=0")
        assertNoPageText("purposes=[]")

        // So does a page of another origin that was listed (fresh web storage, nothing of page 1 or 2 to read)
        tap(app.links["Other origin"])
        waitForPageText("webview-consent-test-2.example.com/page3")
        waitForPageText("vendors=")
        assertNoPageText("vendors=0")
        assertNoPageText("purposes=[]")

        // The app clears its consent: pages loaded afterwards must not get the choice that is gone, even from an origin that
        // was listed, and without calling Transfer again. What the pages stored themselves is theirs to clear, so Clear
        // also wipes the web data of the sample (`WKWebsiteDataStore`), as the Android test clears its web storage: a page
        // that kept its own choice there would show it instead of the shared one. The web view is not recreated, so only
        // the SDK removing the script it added can keep the old consent out.
        tap(app.buttons["webConsentClearButton"])
        // Clear reloads page 1 of the first origin once the web data is gone: wait for it, so its load cannot replace the next
        waitForPageText("webview-consent-test.example.com/page1")
        waitForPageText("didomi ready")
        tap(app.links["Other origin"])
        waitForPageText("webview-consent-test-2.example.com/page3")
        waitForPageText("purposes=[]")
        assertPageText("vendors=0")
    }

    // MARK: Helpers

    /// The notice of the app sometimes is not ready in the first seconds, the SDK then reports an error: refresh once more.
    private func showNoticeFromRefresh() {
        for attempt in 1...2 {
            tap(app.buttons["webConsentRefreshButton"])
            if app.notice.acceptButton.waitForExistence(timeout: timeout + 10) { return }
            XCTAssertLessThan(attempt, 2, "The notice never showed up")
        }
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(element) not found", file: file, line: line)
        element.tap()
    }

    private func waitForEnabled(_ element: XCUIElement) {
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: element)
        wait(for: [enabled], timeout: timeout)
    }

    private func pageText(_ text: String) -> XCUIElement {
        app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func waitForPageText(_ text: String) {
        XCTAssertTrue(pageText(text).waitForExistence(timeout: timeout), "The page never showed '\(text)'")
    }

    private func assertPageText(_ text: String) { waitForPageText(text) }

    private func assertNoPageText(_ text: String) {
        XCTAssertFalse(pageText(text).exists, "The page shows '\(text)'")
    }
}
