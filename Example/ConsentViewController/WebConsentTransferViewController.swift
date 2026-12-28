//
//  WebConsentTransferViewController.swift
//  ConsentViewController_Example
//
//  Shares the consent given in the app with a web view that runs the Didomi Web SDK (`WKWebView.preloadConsent`).
//

import ConsentViewController
import UIKit
import WebKit

/// Hosts a web view with a page that runs the Didomi Web SDK, as a web property migrated to Didomi does. The page knows
/// nothing about the app: it logs what the Web SDK sees, which is what shows if the consent of the app got to it.
class WebConsentTransferViewController: UIViewController {
    /// Notice id of the WEB notice the page runs. The notice id of the app (`BVP3EcHb`) is not a web notice, so the Web SDK
    /// finds no notice to show with it. Replace it with the id of a real web notice to see the notice being skipped.
    static let webNoticeId = "BVP3EcHb"

    /// Real https origins the pages are given. A web view cannot intercept https requests, so the pages are loaded as HTML
    /// with these as base URL (see `WebConsentTransferPage`): each is a separate document with its own origin.
    static let pageOrigins = ["https://webview-consent-test.example.com", "https://webview-consent-test-2.example.com"]

    var onClose: (() -> Void)?

    private let config: Config
    private lazy var consentManager = makeConsentManager()
    private var webView: WKWebView!
    private let webContainer = UIView()
    private let statusLabel = UILabel()
    private let uuidLabel = UILabel()
    private let transferButton = UIButton(type: .system)
    private var hasConsent = false

    init(config: Config) {
        self.config = config
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeConsentManager() -> SPDidomiConsentManager {
        let manager = SPDidomiConsentManager(
            apiKey: config.didomiApiKey,
            noticeId: config.didomiNoticeId,
            language: .English,
            configFileName: config.campaign.configFileName,
            delegate: self
        )
        // The notice of the app sometimes takes longer than a few seconds to be ready
        manager.messageTimeoutInSeconds = 30
        return manager
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setUpControls()
        makeWebView()
        loadPage(at: Self.pageOrigins[0] + "/page1")
        setStatus("Idle")
    }

    // MARK: UI

    private func setUpControls() {
        func button(_ title: String, id: String, action: Selector) -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.accessibilityIdentifier = id
            button.addTarget(self, action: action, for: .touchUpInside)
            return button
        }
        transferButton.setTitle("Transfer", for: .normal)
        transferButton.accessibilityIdentifier = "webConsentTransferButton"
        transferButton.addTarget(self, action: #selector(onTransferTap), for: .touchUpInside)
        transferButton.isEnabled = false

        statusLabel.accessibilityIdentifier = "webConsentStatusLabel"
        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        uuidLabel.accessibilityIdentifier = "webConsentUuidLabel"
        uuidLabel.font = .preferredFont(forTextStyle: .footnote)

        let buttons = UIStackView(arrangedSubviews: [
            button("Clear", id: "webConsentClearButton", action: #selector(onClearTap)),
            button("Refresh", id: "webConsentRefreshButton", action: #selector(onRefreshTap)),
            transferButton,
            button("Close", id: "webConsentCloseButton", action: #selector(onCloseTap))
        ])
        buttons.distribution = .equalSpacing
        let column = UIStackView(arrangedSubviews: [buttons, statusLabel, uuidLabel, webContainer])
        column.axis = .vertical
        column.spacing = 8
        column.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            column.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            column.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            column.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        ])
    }

    private func makeWebView() {
        webView?.removeFromSuperview()
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = self
        webView.accessibilityIdentifier = "webConsentWebView"
        webView.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: webContainer.topAnchor),
            webView.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor)
        ])
        self.webView = webView
    }

    private func loadPage(at url: String) {
        // The Sourcepoint query parameter of the old integration stays, the Didomi Web SDK ignores it
        guard let baseURL = URL(string: url + "?_sp_pass_consent=true") else { return }
        webView.loadHTMLString(WebConsentTransferPage.html(webNoticeId: Self.webNoticeId), baseURL: baseURL)
    }

    private func setStatus(_ status: String) {
        statusLabel.text = status
    }

    // MARK: Actions

    @objc private func onClearTap() {
        SPDidomiConsentManager.clearAllData()
        AppDelegate.clearConsentUserDefaults()
        // Web storage is not part of the data of the SDK: a consent of an earlier run would hide the first page
        WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        ) { [weak self] in
            guard let self else { return }
            // The same web view is reloaded on purpose: the scripts `preloadConsent` added to it stay unless the SDK removes them
            self.loadPage(at: Self.pageOrigins[0] + "/page1")
        }
        hasConsent = false
        transferButton.isEnabled = false
        uuidLabel.text = ""
        setStatus("Cleared")
    }

    @objc private func onRefreshTap() {
        setStatus("Loading")
        consentManager.loadMessage(forAuthId: nil, publisherData: ["foo": AnyEncodable(99)])
    }

    @objc private func onTransferTap() {
        guard hasConsent else { return }
        // The pages of the second origin get the consent before their own scripts run too
        webView.preloadConsent(allowedOrigins: Set(Self.pageOrigins))
        setStatus("Transferred")
    }

    @objc private func onCloseTap() {
        dismiss(animated: true) { [onClose] in onClose?() }
    }
}

// MARK: - SPDelegate
extension WebConsentTransferViewController: SPDelegate {
    func onSPUIReady(_ controller: UIViewController) {
        present(controller, animated: true)
    }

    func onAction(_ action: SPAction, from controller: UIViewController) {}

    func onSPUIFinished(_ controller: UIViewController) {
        // Not `self.dismiss`: this screen is itself presented, and Didomi may have dismissed the notice already
        if controller.presentingViewController != nil { controller.dismiss(animated: true) }
    }

    func onConsentReady(userData: SPUserData) {}

    func onSPFinished(userData: SPUserData) {
        hasConsent = true
        uuidLabel.text = userData.gdpr?.consents?.uuid ?? "NULL"
        transferButton.isEnabled = true
        setStatus("Finished")
    }

    func onError(error: SPError) {
        setStatus("Error")
        print("WebConsentTransfer error:", error)
    }
}

// MARK: - WKNavigationDelegate
extension WebConsentTransferViewController: WKNavigationDelegate {
    /// Links to the test pages load them as new documents with the origin of the link (nothing serves them)
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard navigationAction.navigationType == .linkActivated,
              let url = navigationAction.request.url,
              let origin = url.scheme.flatMap({ scheme in url.host.map { "\(scheme)://\($0)" } }),
              Self.pageOrigins.contains(origin) else {
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        loadPage(at: origin + url.path)
    }
}
