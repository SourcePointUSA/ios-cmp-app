# Didomi integration internals

Notes for maintainers of the Didomi-backed SDK on iOS. They describe how the integration is built, the Didomi limitations it works around, how it is tested and what is still open. What clients must change and can rely on is in [MigrationGuide.md](../MigrationGuide.md).

All classes below live in `ConsentViewController/Classes/DidomiIntegration/`. Everything was written from reading the sources and specs of this branch; claims that were not run are marked.

> **Being changed by PR `didomi_lifecycle_fixes_ios`.** A parallel PR changes error handling, the retry of Didomi's initialization and what `loadMessage` does while a notice is showing. Those parts are marked "being changed by PR didomi_lifecycle_fixes_ios" below and describe the code as it is on `didomi_integration` before that PR.

## Architecture

`SPDidomiConsentManager` is an adapter: it conforms to `SPSDK` (the protocol `SPConsentManager` also conforms to) and is a facade over the Didomi iOS SDK (`Didomi.shared`). Didomi collects and stores consent; the integration translates in both directions. It lives in the same pod as the legacy `SPConsentManager`, which it does not use.

| Part | File | Role |
|---|---|---|
| Orchestrator | `SPDidomiConsentManager.swift` | Initializes Didomi (`handleConsentUIAutomatically = false`), `loadMessage`, preferences, `rejectAll`, custom consent, timeouts, error reporting, the UI bookkeeping (`shownUIs`, `nestedUIs`, `rootUIController`). |
| Event listener | `SPDidomiEventListener.swift` | Registers one Didomi `EventListener` and turns Didomi events into closures the manager sets (`onConsentUIReady`, `onConsentUIFinished`, `onAction`, `onError`, `onConsentChanged`). Prints every mapped click event (`print("DidomiEventType ...")`). |
| Mapper | `SPDidomiConsentManager.swift` (`DidomiUserStatus.toSourcepoint()` and helpers) | Builds `SPUserData` from Didomi's `CurrentUserStatus`. |
| Framework detection | `DidomiUserStatus+Framework.swift` | Tells notices without a framework (GDPR without TCF or GPP, US states without GPP) from the ones with one, to also report Global CMP. |
| IAB keys | `Adapters/Builders/IABDataBuilder.swift` (`IABGPPKeys`, `IABDataBuilder`) | Reads the `IABGPP_*` keys Didomi stores in `UserDefaults`, as stored. |
| Errors | `SPDidomiErrror.swift` | `SPDidomiError`, wraps Didomi's `DidomiErrorEvent` (type and description text only). |
| Event names | `DidomiEventTypeExt.swift` | `CustomStringConvertible` for Didomi's `EventType`, for logging. |

Didomi is consumed as the `Didomi-XCFramework` pod (`ConsentViewController.podspec`, `s.dependency 'Didomi-XCFramework', '2.53.1'`). The podspec has a commented line for using the local `Didomi.xcframework` at the repo root. `Package.swift` has no reference to Didomi. The Didomi iOS source (not part of this repo) is in `didomi/ios`.

### Flow

1. `init` calls `Didomi.shared.initialize(...)` with `handleConsentUIAutomatically = false`, registers `Didomi.shared.onReady` and adds its event listener. `disableDidomiRemoteConfig` is `configFileName != nil` (Didomi's remote config is only skipped when a local config is given).
2. `loadMessage` starts the message timeout, then waits for Didomi to be ready (`pendingLoadMessage`) and syncs the `authId` user if any.
3. If `shouldUserStatusBeCollected()` is `false`, `onConsentReady` and `onSPFinished` are called right away. Otherwise `Didomi.shared.setupUI(containerController:)` is called with a never presented container controller.
4. Didomi builds its UI and fires `onConsentUIReady`; the manager calls `SPDelegate.onSPUIReady(controller)` and the host presents it.
5. User clicks are reported with `onAction`; consent changes with `onConsentReady`.
6. `onConsentUIFinished` calls `onSPUIFinished(controller)` for the root UI, then `scheduleFinish` calls `onSPFinished` (see [Finish settle](#finish-settle-schedulefinish)).

`userData` is built on every read from `Didomi.shared.getCurrentUserStatus()` and nothing is cached. Before Didomi is ready it is `SPUserData()`, because Didomi reports an error if its state is read earlier.

### Threading

Didomi calls its listeners and `onReady` on its own threads. Every closure hops to the main queue before touching the manager's state, so all state is read and written on the main queue only. Every `SPDelegate` callback is delivered on the main queue (`onError` and `onMessageInactivityTimeout` dispatch explicitly). `loadMessage` itself hops to the main queue before doing anything, so calls made in a row are applied in order.

## Lifecycle

### `loadId` supersession

`loadId` identifies the current `loadMessage`. It is incremented by every `loadMessage` and when the message timeout expires. The work that continues asynchronously (`proceedLoadingMessage` after Didomi became ready, the `authId` sync callback) captures the `loadId` it started with and returns if it no longer matches. Effects:

- A second `loadMessage` supersedes the first: the first one's pending state is replaced (`pendingLoadMessage` only holds the latest), its sync listener is removed (`removeSyncListener`), `shownUIs` is emptied and the finish wait is cancelled. **No callback is made for the replaced call**, not even `onError` (open item).
- After a timeout the load is over: `pendingLoadMessage` is cleared, `isDecidingMessage` is reset and anything that comes in later for it (Didomi becoming ready, a sync) is ignored, so a notice is not shown for a load that already failed (spec: "calls onError when the message is not ready within the timeout").
- `loadId` does **not** guard the UI events: `onConsentUIReady` and `onConsentUIFinished` are handled whatever load they belong to.

> Reload while a notice is showing: `loadMessage` has no guard against being called while a UI is on screen. It resets `shownUIs` and the finish wait and asks Didomi to set up a UI again. **Being changed by PR didomi_lifecycle_fixes_ios.**

### Ready and the pending load

`isDidomiReady` is set from `Didomi.shared.onReady`. A `loadMessage` that arrives earlier is kept in `pendingLoadMessage` and run when Didomi gets ready. The preferences, `rejectAll` and `dismissMessage` are not queued: they call Didomi straight away.

### `isDecidingMessage`

`true` from `loadMessage` until it is known whether a message is needed (after Didomi is ready, the sync and `shouldUserStatusBeCollected()`). Consent changes in the meantime, for example the consent synced from another device or a migration, are not reported as separate `onConsentReady` calls: the decision reports the consent itself. This is what makes a returning user get exactly `onConsentReady` then `onSPFinished` once each.

### Initialization errors

`Didomi.shared.initialize` is called once, in `init`. An initialization failure reaches `onError` through Didomi's error event; `isDidomiReady` stays `false`, so a later `loadMessage` waits for readiness and ends with the message timeout. Nothing calls `initialize` again. **Being changed by PR didomi_lifecycle_fixes_ios** (initialization retry).

### Several managers

Didomi is a process-wide singleton, but each `SPDidomiConsentManager` calls `Didomi.shared.initialize(...)` in its `init` and adds its own event listener. A second manager therefore re-initializes the singleton and **every manager receives every event**, so both call their delegate for the same UI and consent change. `deinit` removes the manager's listeners and cancels its work items. There is no active-instance arbitration like Android's `ActiveClient` (open item).

## Notice UI model

### `shownUIs`

Every UI Didomi reports (`onConsentUIReady`) is appended, weakly, to `shownUIs`, and `currentUIController` points at the last one: it is the controller the user's `onAction` comes from (an action with no `currentUIController` is dropped). `shownUIs` is how the SDK knows when no consent UI is left on screen.

### `rootUIController` and `nestedUIs`

The host is only asked to present one UI at a time.

- The first UI (or any UI when the root is not on screen any more) becomes `rootUIController`, `nestedUIs` is reset and `onSPUIReady(controller)` is called.
- A UI reported while the root is on screen (`isShowing`: `presentingViewController != nil && !isBeingDismissed`) is nested. The SDK presents it itself, on top of the topmost presented controller of the root, and does not tell the host. Reporting the root again is ignored.
- `onConsentUIFinished` for a nested UI: if it is still showing the SDK dismisses it (Didomi dismisses some by itself, for example the preferences once the user consents) and does not call the delegate. For any other controller `onSPUIFinished` is called, so the host dismisses the root.

`onConsentUIReady` also cancels the message timeout and the finish wait.

### Finish settle (`scheduleFinish`)

Didomi can report UIs as finished in a different number and order than it showed them (the notice and the preferences over it, a preferences Didomi dismisses itself). So `onSPFinished` is not tied to a finished event. After every finished event `scheduleFinish` cancels the previous wait and schedules a check in 0.5 s:

- drop the deallocated controllers from `shownUIs`;
- if none of them is showing, empty `shownUIs` and call `onSPFinished(userData:)` once;
- if one is still showing (the host has not dismissed it yet) retry, 0.5 s later, up to `finishCheckRetries = 4` times; the retry budget exhausted, **nothing is called**.

That is 5 checks in about 2.5 s counted from the last finished event. A UI still presented after that means `onSPFinished` is never called for the flow (open item). A new `onConsentUIReady` cancels the wait; a new `loadMessage` cancels it too.

## Timeouts

`messageTimeoutInSeconds` defaults to `SPConsentManager.DefaultTimeout` (30 s); `<= 0` disables it. It is read when `startMessageTimeout()` runs, at the start of `loadMessage`, and is not applied to a load in progress. It covers readiness, the sync and the UI creation. It is cancelled by `onConsentUIReady`, by the "no message needed" path and by `onError`. On expiry: `loadId += 1`, `pendingLoadMessage = nil`, `isDecidingMessage = false`, the sync listener is removed and `onError(RenderingAppTimeoutError())` is called. Specs: default 30, `onError` on a tiny timeout and no UI afterwards, no error when ready in time, disabled when 0.

The preferences flow has no timeout and does not check readiness (open item).

## `authId`

`proceedLoadingMessage` skips the sync for a `nil` or empty `authId` or when it equals `syncedAuthId`. Otherwise it adds a Didomi `EventListener` for `syncReady` and `syncError` (both continue the load) and calls `setUser(DidomiUserParameters(userAuth: UserAuthWithoutParams(id:)))`. The continuation checks `loadId`, removes the listener, remembers `syncedAuthId` and goes on to the consent check. If neither sync event arrives the load waits for the message timeout. The sync result is not verified on a device; the spec asserts that an `authId` does not block the flow.

## Custom consent

`customConsentGDPR` / `deleteCustomConsentGDPR` call `updateCustomConsentGDPR`: wait for `Didomi.shared.onReady`, hop to the main queue, then

1. translate Sourcepoint ids to Didomi ids with `didomiIds(forSourcepointIds:in:)` over `getRequiredPurposes()` and `getRequiredVendors()`: a candidate matches when the wanted set contains its `namespaces.sp`, or its Didomi id **when it has no `sp` namespace** (`spId ?? didomiId`);
2. vendors without an `iab2` namespace are custom vendors: `setUserStatus` takes their ids with the `c:` prefix that Didomi uses internally;
3. start from `getUserStatus()` and change only the given ids (`setUserStatus` replaces the user's whole choices): `categories` and `legIntCategories` map to consent and legitimate-interest purposes, `vendors` to consent vendors, legitimate-interest vendors are passed through unchanged;
4. call `setUserStatus(...)` and `handler(getCurrentUserStatus().toSourcepoint().gdpr?.consents ?? SPGDPRConsent.empty())`.

Unknown ids are skipped silently and the call still reaches the handler. `setUserStatus` is a consent change for Didomi, so `onConsentChanged` and therefore `onConsentReady` should follow; this is not asserted by a spec. The handler is on the main queue. If Didomi never gets ready it is never called.

## Language

`language` goes through `SPMessageLanguage.rawValue` (the Sourcepoint short code, `""` for `.BrowserDefault`) into `DidomiInitializeParameters.languageCode` (`nil` for `""`). `messageLanguage` is a stored property assigned in `setupDidomi` and **never read afterwards**; there is no `didSet` (unlike `SPConsentManager`, where it propagates to the coordinator) and no call to Didomi's language update API. Changing it at runtime has no effect (open item). Didomi only applies languages enabled in the notice. The short codes are Sourcepoint's, they are not mapped to Didomi's codes (for example the Chinese and Portuguese variants), **not verified** against Didomi's list.

## Error handling

> **Being changed by PR didomi_lifecycle_fixes_ios.** What follows is the behaviour on `didomi_integration` before that PR.

`onError(_:)` is the single exit: it ends the `MessageFlow` log, then on the main queue it calls `clearAllData()` (`Didomi.shared.reset()`) when `cleanUserDataOnError` is set, cancels the message timeout and calls `SPDelegate.onError`. It is used for Didomi's error events (wrapped in `SPDidomiError`, `SPError(error:)`) and for the timeout. There is no distinction between transient (network) and other errors, so `cleanUserDataOnError` wipes the consent on a timeout too (Android never does for network-related errors). Errors do not reset `loadId` (only the timeout does) and do not end a load that is in progress, apart from the timeout. `gracefullyDegradeOnError` of `SPConsentManager` has no counterpart.

## Saved consent and `onConsentReady`

`onConsentChanged` (Didomi's `consentChangedWithObject`) calls `onConsentReady(userData:)` when Didomi is ready and no `loadMessage` is deciding. It is therefore called for the user's choice, `rejectAll`, custom consent and changes made directly on `Didomi.shared` (spec: "is called for every consent change"). Nothing holds `onSPFinished` back until Didomi has saved the consent, unlike Android's `SavedConsentGate`; the 0.5 s settle delay is a side effect that makes a stale read unlikely, **not verified**.

## Sharing consent with WebViews

`WKWebView.preloadConsent()` and `preloadConsent(allowedOrigins:)` (`SPWebViewExtensions.swift`) wait for `Didomi.shared.onReady`, hop to the main queue and hand the work to `WebViewConsentSharing` (`WebViewConsentSharing.swift`, specs in `Migration/WebViewConsentSharingSpec`), which has `shouldConsentBeCollected` and `getJavaScriptForWebView` injected (a class, so the registry has an owner) and talks to the web view through `WebViewScriptHost`:

- Nothing is shared while `shouldConsentBeCollected()` is true: the Didomi script hides the web notice and sets the user status, so running it without a choice would leave the web user unasked. A script registered by an earlier call is removed then.
- Otherwise the script runs in the loaded page (`evaluateJavaScript`) and is registered as a `WKUserScript` at document start, in the main frame only, so it runs before the scripts of the next pages. The script queues on `window.didomiOnReady`, which the Web SDK runs before it decides on its notice. `WKUserContentController` can only remove all its scripts, so the script of the SDK is tracked with an associated object and the others are put back when it is replaced.
- `WKUserScript` cannot be scoped to origins, so the script is wrapped in a guard on `window.location.origin`. The origins are the `allowedOrigins` of the caller, else the origin of `webView.url`, else none (only the loaded page is served): never all origins, since the script carries the consent token and user id. Origins are lowercased and stripped of trailing slashes.
- The script is a snapshot of the consent token, so `WebViewConsentSharing` remembers every web view it shared with (`NSMapTable` with weak keys, with the origins resolved at that time: a `nil` `allowedOrigins` keeps the origin the page had then, so a web view that navigated elsewhere never hands the consent to that site). `WebViewConsentSharing.shared` is the instance behind `preloadConsent()`. `refresh()` replaces the script (generated once) of each of them, or removes it when `shouldConsentBeCollected()`; it does not run the script on the displayed page. `SPDidomiConsentManager` calls it on the main queue from `onConsentChanged` when Didomi is ready (also while a message is being decided, before the `onConsentReady` forwarding). `clearAllData()` (also used by `cleanUserDataOnError`, the only reset path) calls `removeAll(thenRun:)`: `removeAll()` and then `Didomi.shared.reset()`, both right away on the main thread, both queued on main in that order from another thread (no `main.sync`, to avoid a deadlock; a `loadMessage` that follows hops to main and runs after the reset). Only the script of the SDK is touched, the ones of the app stay. A consent that expires produces no Didomi event, so the script stays until the next consent change, `preloadConsent()` or clear; nothing polls for expiry. Nothing is persisted: the client calls `preloadConsent()` for every web view after a process restart. Already loaded pages keep what the Web SDK stored in web storage and cookies; the app clears those. The registry is main thread only.
- The Sourcepoint bridge (`sp.readyForConsent` and `sp.loadConsent` with the `webConsentPayload`) is kept only in the deprecated `preloadConsent(from:)`, when the consent has a payload (legacy `SPConsentManager`); `SPDidomiConsentManager` consents never do.

## Mapping Didomi to `SPUserData`

`DidomiUserStatus.toSourcepoint()` switches on `regulation`:

- `.gdpr` fills `gdpr`; also `globalcmp` when `isGDPROnly` (the regulation is GDPR, `IABTCF_gdprApplies` is not `1` and `IABGPP_GppSID` is empty).
- `.ccpa` fills `ccpa`.
- the US state regulations fill `usnat`; also `globalcmp` when `isUSOnly` (the applicable regulation configuration is `mixed` and GPP section 7 is not in force).
- `.custom` fills `globalcmp`.
- anything else, and `preferences`, stay `nil`.

Until the user made a choice (`shouldUserStatusBeCollected()` is `true`) Didomi reports every vendor and purpose as disabled; that is not a choice, so the campaign is an empty consent that applies.

Details: vendor and purpose ids are reported as their Sourcepoint id (`namespaces.sp`), the GDPR vendor falls back to the Didomi id, purposes without a Sourcepoint id are skipped; `expirationDate` is Didomi's `updated` plus one year; the lists are sorted because Didomi's statuses are dictionaries; `tcfData` takes the TC string and the additional consent string from Didomi and the rest of the `IABTCF_*` keys (`tcfUserDefaultsKeys`) from `UserDefaults`; `usPrivacyString()` prefers `IABGPP_6_String`; `usnatConsentStatus` has no granular (sell, share, sensitive data, GPC) data. `googleConsentMode`, `webConsentPayload` and `childPmId` are `nil`.

## Known Didomi limitations

- **TCF is off for local configurations on release builds.** Didomi enables TCF only on debug builds or when the configuration was downloaded from Didomi. With `configFileName` on a release Didomi SDK no TC string and no `IABTCF_*` consent keys are produced. The specs document this (`euconsent` is not asserted). Production uses the hosted configuration.
- **Didomi is a singleton with a single preferences screen**, so the per-campaign Privacy Manager methods are aliases of one call and ids and tabs are meaningless.
- **Reset before ready is deferred** until Didomi is ready, which wipes whatever is migrated meanwhile. The specs only reset a Didomi that is already ready.
- **Migration of Sourcepoint consent** lives in Didomi (`SourcepointMigrationServiceImpl` and the `SP*Migrator` classes in the Didomi iOS source), not in this repo. GDPR, CCPA, USNat and the Global CMP fallback are covered by `SPDidomiMigrationSpec` for valid state; expiry is not covered here.

## Testing notes

Quick/Nimble specs in `Example/ConsentViewController_ExampleTests`:

- `Migration/SPDidomiConsentManagerSpec`: the manager against the real Didomi SDK with a local GDPR configuration (`BundleSwizzler` redirects Didomi's configuration lookup): id translation, `userData` before ready, `onSPUIReady`, `onConsentReady`, custom consent, timeouts, returning users, errors and `cleanUserDataOnError`, finish settle, `onAction` publisher data, `authId`.
- `Migration/SPDidomiMigrationSpec`: Sourcepoint state migration for GDPR, CCPA and USNat, accepted and rejected.
- `Migration/IABGPPKeysSpec`: reading the `IABGPP_*` keys.
- `DidomiIntegration/...`: the adapters, builders and providers (see the next section).

UI tests in `Example/SPGDPRExampleAppUITests` drive the Example app one campaign at a time (`-campaign=<gdpr|ccpa|usnat>`): accept/reject through the notice, translated message, preferences, clearing consent, custom vendor persistence. They use the local configurations in `Example/ConsentViewController`.

None of these were run for this documentation change.

## Dead code cleanup

`GDPRConsentAdapter`, `CCPAConsentAdapter`, `UserDataAdapter`, `AcceptedCategoriesBuilder`, `AcceptedVendorsBuilder`, `ConsentStatusBuilder`, `VendorGrantsBuilder`, `VendorProvider` and `PurposeProvider` are not referenced by `SPDidomiConsentManager`, which maps through `DidomiUserStatus.toSourcepoint()`; only their own specs use them (`UserDataAdapter` also only reports `gdpr` and `ccpa`, and maps `cpra` to `ccpa`, unlike the manager). `IABDataBuilder` and `IABGPPKeys` are in use. The `print` in `SPDidomiEventListener` logs every click event.

## Open items

Found comparing with the Android integration:

- [ ] A second `SPDidomiConsentManager` re-initializes the Didomi singleton and receives every event; no active-instance rule.
- [ ] `onSPFinished` is dropped when the host takes longer than about 2.5 s to dismiss the UI after Didomi finished it.
- [ ] A `loadMessage` replaced by another one is silent: no `onError` for the replaced call.
- [ ] The preferences flow has no timeout and no readiness check or queueing.
- [ ] `messageLanguage` updates after initialization have no effect (no Didomi language update).
- [ ] No no-argument preferences API; the five per-campaign methods ignore their arguments.
- [ ] `onMessageInactivityTimeout` is never called (Android has an opt-in timer).
- [ ] Network errors and timeouts wipe consent when `cleanUserDataOnError` is set (error handling and init retry: being changed by PR didomi_lifecycle_fixes_ios).
- [ ] Unknown custom consent ids are skipped silently.
- [ ] Verify migration of expired Sourcepoint consent (users should be asked again).
- [ ] Verify tvOS, and the build of the Swift Package and Carthage distributions with Didomi.
- [ ] Remove the dead adapters, builders and providers, and the debug `print`.
- [ ] Check the legacy `ccpa` notice with a Didomi-hosted configuration.
