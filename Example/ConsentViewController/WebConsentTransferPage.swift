//
//  WebConsentTransferPage.swift
//  ConsentViewController_Example
//

import Foundation

/// The page of a property migrated to the Didomi Web SDK. Nothing on it knows about the native app: it logs what the Web SDK
/// sees (consent status, whether the notice is shown) in a `<pre>`, which is what the UI test reads.
enum WebConsentTransferPage {
    static let sdkApiKey = "eea5ad63-29d4-4552-9dac-2edebe1fe518"

    static func html(webNoticeId: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Consent Transfer Test</title>
          <style>
            body { font-family: sans-serif; margin: 16px; }
            pre { background: #ddd; padding: 8px; white-space: pre-wrap; word-break: break-all; }
          </style>
          <script>
            window.gdprAppliesGlobally = true;
            window.didomiOnReady = window.didomiOnReady || [];
            window.didomiEventListeners = window.didomiEventListeners || [];
            var log = [];
            function show(line) {
              log.push(line);
              var el = document.getElementById('log');
              if (el) el.textContent = log.join('\\n');
            }
            window.didomiOnReady.push(function (Didomi) {
              document.getElementById('where').textContent = location.origin + location.pathname;
              var status = Didomi.getUserConsentStatusForAll();
              show('didomi ready: shouldConsentBeCollected=' + Didomi.shouldConsentBeCollected() +
                ' purposes=' + JSON.stringify(status.purposes.enabled) + ' vendors=' + status.vendors.enabled.length);
              show('isConsentRequired=' + Didomi.isConsentRequired() + ' regulation=' + JSON.stringify(Didomi.getRegulation && Didomi.getRegulation()) +
                ' noticeVisible=' + Didomi.notice.isVisible() + ' apiVersion=' + (Didomi.version || ''));
            });
            window.didomiEventListeners.push({
              event: 'notice.shown',
              listener: function () { show('notice.shown'); }
            });
          </script>
          <script async src="https://sdk.privacy-center.org/\(sdkApiKey)/loader.js?target_type=notice&target=\(webNoticeId)"></script>
        </head>
        <body>
          <h1>Consent Transfer Test</h1>
          <p id="where"></p>
          <p><a id="next" href="https://webview-consent-test.example.com/page2?_sp_pass_consent=true">Next page</a> |
            <a id="same" href="https://webview-consent-test.example.com/page1?_sp_pass_consent=true">Page 1</a> |
            <a id="other" href="https://webview-consent-test-2.example.com/page3?_sp_pass_consent=true">Other origin</a></p>
          <pre id="log"></pre>
        </body>
        </html>
        """
    }
}
