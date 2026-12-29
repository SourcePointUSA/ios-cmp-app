# Migrating to the Didomi-backed SDK

The Didomi-backed SDK uses the [Didomi SDK](https://developers.didomi.io/cmp/mobile-sdk/ios) as its engine: Didomi collects, presents and stores consent. The Sourcepoint public API you already use (`SPSDK`, `SPDelegate`, `SPUserData`) is kept as close as possible, but some changes are required.

This guide lists what you have to change in your code (**syntax**) and what behaves differently even if your code compiles (**semantics**). The sections below it are the version-to-version guides.

How it is wired on iOS: the Didomi-backed SDK is a second class, `SPDidomiConsentManager`, that ships in the same `ConsentViewController` pod next to the legacy `SPConsentManager`. Both conform to `SPSDK`, so code typed against `SPSDK` and `SPDelegate` keeps compiling when you swap the initializer. `SPConsentManager` is untouched and keeps working as before; nothing in this guide applies to it.

Status used in the tables below:

| Status | Meaning |
|---|---|
| **Works** | Supported on top of Didomi. |
| **Approximate** | Supported, with the differences described. |
| **Ignored** | The method or argument still compiles, but has no effect. |
| **Removed** | Does not exist on `SPDidomiConsentManager`. |

> Everything below was written from the source of `SPDidomiConsentManager` and from the specs in `Example/ConsentViewController_ExampleTests`. Statements are marked **not verified** where no spec or run backs them.

## Contents

1. [Update the dependency](#1-update-the-dependency)
2. [Swap the initializer](#2-swap-the-initializer)
3. [Method by method](#3-method-by-method)
4. [Behaviour changes](#4-behaviour-changes)
5. [Supported regulations and limits](#5-supported-regulations-and-limits)
6. [`SPUserData` differences](#6-spuserdata-differences)
7. [Existing users](#7-existing-users)
8. [tvOS](#8-tvos)
9. [Differences with the Android SDK](#9-differences-with-the-android-sdk)

---

## 1. Update the dependency

`ConsentViewController` now depends on the `Didomi-XCFramework` pod (pinned in `ConsentViewController.podspec`). CocoaPods pulls it in transitively, you must not add or pin Didomi yourself. Expect a larger app binary.

Swift Package Manager and Carthage: `Package.swift` still points at the legacy binary and has no reference to Didomi, so those distributions are **not** set up for the Didomi-backed SDK in this repository. Use CocoaPods.

## 2. Swap the initializer

The Didomi configuration replaces the Sourcepoint account, property and campaign configuration.

```diff
-lazy var consentManager: SPSDK = { SPConsentManager(
-    accountId: 22,
-    propertyId: 16893,
-    propertyName: try! SPPropertyName("mobile.multicampaign.demo"),
-    campaigns: SPCampaigns(gdpr: SPCampaign(), usnat: SPCampaign()),
-    delegate: self
-)}()
+lazy var consentManager: SPSDK = { SPDidomiConsentManager(
+    apiKey: "<didomi-api-key>",
+    noticeId: "<didomi-notice-id>",
+    language: .BrowserDefault,   // optional, .BrowserDefault by default
+    configFileName: nil,         // required parameter, pass nil in production
+    delegate: self
+)}()
```

| Parameter | Notes |
|---|---|
| `apiKey` | Didomi API key. |
| `noticeId` | Didomi notice id. Required (a `String`, unlike on Android where it is optional). |
| `language` | Defaults to `.BrowserDefault` (the device language, Didomi decides). Applied once at initialization, see [Language](#language). |
| `configFileName` | Name of a Didomi configuration JSON file bundled with the app. It is also what turns Didomi's remote configuration off: Didomi is initialized with `disableDidomiRemoteConfig = (configFileName != nil)`. For development and testing only. Pass `nil` in production. The parameter has no default value, you have to write it. |
| `delegate` | Your `SPDelegate`. |

Didomi is always initialized with `handleConsentUIAutomatically = false`: Didomi never presents anything by itself, it hands its view controllers to you (see [Notice presentation](#notice-presentation-and-dismissal)). Didomi's other initialization parameters (provider id, country/region override, underage, `apiPath`, ...) are not exposed.

Removed from the initializer (there is no equivalent, the Didomi notice decides): `accountId`, `propertyId`, `propertyName`, `campaigns` (`SPCampaigns`, `SPCampaign`, `gdpr`/`ccpa`/`usnat`/`ios14`/`globalcmp`/`preferences`, `transitionCCPAAuth`, `supportLegacyUSPString`, `GPPConfig`), `campaignsEnv`/`environment`, targeting params and the `SPConsentManager` convenience initializers. Everything that depends on a Sourcepoint property is gone: for example the Privacy Manager ids and the GPP (MSPA) options, which you configure in the Didomi console.

`SPDidomiConsentManager` is an `@objcMembers` class, the same initializer is available from Objective-C.

## 3. Method by method

### `SPSDK`

| Member | Behaviour | Status |
|---|---|---|
| `loadMessage(forAuthId:publisherData:)` (both overloads) | Shows Didomi's notice if consent is needed, see [Loading a message](#loading-a-message). `authId` is synced first, see [`authId`](#authid). `publisherData` only goes along with `onAction`, see [`onAction`](#onaction). | **Works** |
| `loadGDPRPrivacyManager`, `loadCCPAPrivacyManager`, `loadUSNatPrivacyManager`, `loadGlobalCmpPrivacyManager`, `loadPreferenceCenter` | All five open Didomi's preferences screen, the one of the regulation that applies to the user. `id`, `tab` and `useGroupPmIfAvailable` are **ignored**, as is `privacyManagerTab`. Calling `loadCCPAPrivacyManager` for a user in the GDPR regulation opens the GDPR preferences. There is no timeout and no readiness check on this call, see the [internals](docs/didomi-integration-internals.md). | **Ignored** arguments |
| `rejectAll(campaignType:)` | `campaignType` is ignored: Didomi rejects every purpose and vendor (`setUserDisagreeToAll`). `onConsentReady` follows through Didomi's consent changed event. A displayed UI is **not** dismissed. | **Works**, argument ignored |
| `customConsentGDPR(...)`, `deleteCustomConsentGDPR(...)` | See [Custom consent](#custom-consent). | **Approximate** |
| `dismissMessage()` | Hides Didomi's notice if it is visible, else its preferences. The usual `onSPUIFinished` / `onSPFinished` follow when Didomi reports the UI as finished. | **Works** |
| `userData` | Built from Didomi's current user status on every read, see [`SPUserData` differences](#6-spuserdata-differences). Before Didomi is ready it is an empty `SPUserData()` (no error is raised). | **Approximate** |
| `gdprApplies`, `ccpaApplies`, `usnatApplies`, `globalcmpApplies` | Read from `userData`. Only the regulation that applies to the user is `true`; all are `false` until Didomi is ready. | **Approximate** |
| `SPDidomiConsentManager.clearAllData()` | Calls `Didomi.shared.reset()` only. It does not remove other keys from `UserDefaults` (the Example app wipes `IAB*`, `didomi*` and `sp*` keys itself) and it does not dismiss a displayed UI. When Didomi is not ready yet the reset is deferred until it is. | **Approximate** |
| `cleanUserDataOnError` | When `true`, every `onError` first calls `clearAllData()`. This includes timeouts and Didomi errors, with no exception for network errors. Error handling is being reworked, see the note in [Behaviour changes](#4-behaviour-changes). | **Works** |
| `messageTimeoutInSeconds` | Defaults to 30 s, like the legacy SDK. `<= 0` disables it. See [Timeouts](#timeouts). | **Works** |
| `messageLanguage` | Can be set, but has **no effect** after initialization. See [Language](#language). | **Ignored** |
| `privacyManagerTab` | Has no effect. | **Ignored** |
| `VERSION` | Same value as `SPConsentManager.VERSION`. | **Works** |
| `ios14` campaign and native messages | The `ios14` campaign is gone with the campaigns, native messages are never delivered (`onSPNativeMessageReady` is never called). | **Removed** |
| `loaded(_:)`, `finished(_:)`, `action(_:from:)` (`SPMessageUIDelegate`) | Required by `SPSDK` but empty: they do nothing. | **Ignored** |

### `SPDelegate`

| Callback | Behaviour | Status |
|---|---|---|
| `onSPUIReady(_ controller:)` | `controller` is Didomi's view controller (notice or preferences). **You present it.** The SDK itself presents the UIs that Didomi stacks on top of it (for example the preferences over the notice), you only ever see one UI at a time. | **Works** |
| `onSPUIFinished(_ controller:)` | **You dismiss it.** Only called for the controller you were given in `onSPUIReady`, never for the nested ones the SDK presented. | **Works** |
| `onConsentReady(userData:)` | Called for **every** consent change Didomi reports (the user's choice, `rejectAll`, custom consent, a change made directly on `Didomi.shared`), and when no UI is needed. Not called for changes that happen while `loadMessage` is still deciding whether a notice is needed (that decision reports the consent itself). | **Works** |
| `onSPFinished(userData:)` | Called once when the SDK is done, see [Notice presentation](#notice-presentation-and-dismissal). | **Works** |
| `onAction(_:from:)` | See [`onAction`](#onaction). The returned value does not exist in the iOS API, and what you add to the action is not sent anywhere. | **Approximate** |
| `onError(error:)` | Didomi errors arrive as `SPError` wrapping an `SPDidomiError` (its `debugDescription` carries Didomi's error type and text). The message timeout arrives as `RenderingAppTimeoutError`. | **Works** |
| `onMessageInactivityTimeout()` | **Never called.** The Didomi-backed SDK has no inactivity timer. The method exists on the class only to satisfy the protocol; nothing calls it. | **Ignored** |
| `onSPNativeMessageReady(_:)` | Never called. | **Removed** |

All callbacks are delivered on the main queue.

## 4. Behaviour changes

> **Under change.** Error handling, retrying Didomi's initialization and calling `loadMessage` while a notice is showing are being changed by a separate pending change. Where this guide describes those parts (`cleanUserDataOnError`, the "initialization failure" and "replaced `loadMessage`" rows of the Android table) it describes the behaviour before that change; check the release notes of the version you use.

### One regulation per launch

Didomi picks the regulation that applies to the user from the notice configuration (and the user's location), and shows the notice of that regulation only. `loadMessage` no longer walks through several campaigns (GDPR then USNat, ...). The Example app therefore runs one campaign at a time (`-campaign=<gdpr|ccpa|usnat>`).

### Loading a message

1. `loadMessage` starts the [message timeout](#timeouts) and waits for Didomi to be ready.
2. When `authId` is given, the user is synced first.
3. If Didomi says no notice is needed: `onConsentReady` and `onSPFinished` are called, once each and in that order (this is what the specs assert, including for users migrated from Sourcepoint), and `onSPUIReady` is not called.
4. Otherwise Didomi creates its UI and `onSPUIReady(controller)` is called.

Calling `loadMessage` again supersedes the previous call: callbacks that belong to the earlier call are dropped, **without** an `onError` for it. Do not call it again while a notice is on screen, the SDK does not guard that.

### Notice presentation and dismissal

- Present the controller you receive in `onSPUIReady` and dismiss it in `onSPUIFinished`.
- `onSPFinished` is called when no Didomi UI is on screen any more, checked after the last UI-finished event: the SDK waits 0.5 s and, if a Didomi UI is still presented (you have not dismissed it yet), looks again, up to 4 more times. **If the UI is still presented about 2.5 s after Didomi finished it, `onSPFinished` is never called.** Dismiss from `onSPUIFinished` and do not delay it (long dismissal animations included).
- Didomi can report UIs as finished in a different number and order than it showed them (the notice and the preferences over it, a preferences that Didomi dismisses itself when the user consents). The SDK settles this and calls `onSPFinished` once. The spec covers "notice + preferences, finished more than once in a row".
- A new UI shown while the SDK is waiting to finish cancels the wait.

### Timeouts

`messageTimeoutInSeconds` (default 30 s, same as the legacy SDK; Android's builder default is 5 s) covers Didomi's initialization, the `authId` sync and the creation of the notice. It is cancelled when Didomi's UI is ready, when no UI is needed and on any error. When it runs out `onError(RenderingAppTimeoutError)` is called and the load is over: a notice that Didomi would show later is **not** shown for it. `<= 0` disables the timeout. It is read when `loadMessage` is called: changing it afterwards only affects the next call. The preferences flow (`loadGDPRPrivacyManager` and friends) has no timeout.

### `onAction`

Called on the main queue when the user clicks in Didomi's UI, with the controller of the last UI Didomi reported.

- `type` is `.AcceptAll` (notice agree, preferences agree to all), `.RejectAll` (notice disagree, preferences disagree to all) or `.SaveAndExit` (preferences save). No other type is ever reported (for example no `.ShowPrivacyManager`, `.Dismiss` or `.Custom`).
- `publisherData` is the one given to `loadMessage`, converted to `[String: String]` (non-string values use their textual representation, `42` becomes `"42"`). You can add to it in the callback, nothing is sent to a server.
- All other fields are empty. Choices made with `rejectAll` or custom consent are not reported as actions.
- The order against `onConsentReady` is not guaranteed.

### `authId`

`authId` is set as Didomi's organization user id: Didomi syncs the user's consent across devices and the load waits for the sync (bounded by the message timeout) before deciding if a notice is needed.

- If the sync fails (`syncError`), the load goes on with the local consent.
- The same `authId` is synced only once per `SPDidomiConsentManager`; a repeated `loadMessage` with it does not sync again.
- A different `authId` syncs the new user.
- A `nil` or empty `authId` leaves the current user in place, it does not log out. To forget the user use `clearAllData()`.
- Sync has to be enabled in the Didomi console, **not verified** from the iOS SDK. The spec only asserts that passing an `authId` does not block the message flow.

### Custom consent

`customConsentGDPR(...)` and `deleteCustomConsentGDPR(...)` grant or revoke consent on top of the user's current choices.

- `vendors` and `categories` are Sourcepoint ids, matched against the Sourcepoint id (`namespaces.sp`) of Didomi's required vendors and purposes. A vendor or purpose that has **no** Sourcepoint id is matched by its Didomi id. One that has a Sourcepoint id is matched by it only, its Didomi id is not accepted.
- `categories` change the consent purposes, `legIntCategories` the legitimate-interest purposes, `vendors` the consent vendors. Legitimate-interest vendors are left as they are.
- Ids Didomi does not know are **skipped silently**: no `onError`, and the handler is still called (spec: "leaves ids Didomi doesn't know untouched"). Android reports them with `onError`.
- If Didomi is not ready yet the call is queued until it is (Android reports an error instead). The handler is never called if Didomi never becomes ready.
- The handler is called once, on the main queue, with the resulting GDPR consent. When the user's regulation is not GDPR it receives `SPGDPRConsent.empty()`.
- The change is a consent change for Didomi, so `onConsentReady` is expected to be called as well, **not verified** by a spec.

### Language

The language is resolved once, in the initializer: `language` mapped to its Didomi language code (an empty code for `.BrowserDefault`, which lets Didomi decide, device language first). Didomi applies it only if it is enabled in the notice, otherwise it keeps its own choice without an error. `messageLanguage` is an ordinary stored property on this class: changing it at runtime does nothing (on `SPConsentManager` it propagates to the SDK).

### Storage

Didomi owns consent storage. The legacy Sourcepoint state (`sp.state`) is only read by Didomi's migration at first launch, see [Existing users](#7-existing-users). Consent is also written by Didomi to the standard IAB keys in `UserDefaults`, see [Supported regulations and limits](#5-supported-regulations-and-limits).

### Sharing consent with a `WKWebView`

Keep calling `preloadConsent` on the web views of your app, now without an argument: `webView.preloadConsent()`. `preloadConsent(from: SPUserData)` still compiles, is **deprecated**, and with `SPDidomiConsentManager` ignores its argument (the consent is read from Didomi). It keeps the Sourcepoint behaviour only for `SPConsentManager`, where the consent has a `webConsentPayload`.

The call shares the consent through Didomi ([Didomi documentation](https://developers.didomi.io/cmp/mobile-sdk/share-consent-with-webviews)): it waits for Didomi to be ready, runs the script of `Didomi.shared.getJavaScriptForWebView()` in the page that is loaded (it hides the notice of the Didomi Web SDK and sets the user status), and registers the same script as a document start `WKUserScript` so every later page gets the consent before its own scripts run. `WKUserScript` cannot be limited to origins, so the script checks `window.location.origin` itself and only runs for the origin of the page that was loaded, or for the `allowedOrigins` you pass to `preloadConsent(allowedOrigins:)`. The script carries the consent token and user id and is never handed to other origins. Details and an example: [README](README.md#sharing-consent-with-a-wkwebview).

Prerequisites and limits:

- **Web properties migrate before the app.** The page has to run the Didomi Web SDK. The Sourcepoint bridge (`sp.readyForConsent` / `sp.loadConsent`) is gone with Didomi: it needs the `webConsentPayload` that Didomi does not have. A page that still runs the Sourcepoint Web SDK gets no consent from the app.
- **Which combinations work.** Web on Didomi (zero lift or not) with the app on this SDK (zero lift): supported, this is what `preloadConsent` does. Web on Didomi with the app migrated cleanly to the Didomi native SDK: supported, the app calls `getJavaScriptForWebView()` itself, so zero lift is not needed on both sides. Web still on Sourcepoint with the app on Didomi: not supported.
- The vendors of the web property should be the same as, or a subset of, those of the app, otherwise the web notice is shown to collect the others.
- Nothing is shared while the app has no valid consent. The SDK keeps the pages it shared with in sync: the script for later pages is dropped when you call `clearAllData()` or when the consent has to be collected again, and refreshed when the consent changes, so you do not call `preloadConsent()` again for that. A page that is already loaded keeps what the Web SDK stored itself, clearing web storage and cookies (`WKWebsiteDataStore`) is up to the app. Nothing survives a process restart: call `preloadConsent()` whenever you create a `WKWebView`. A consent that expires produces no event, so the script stays until the next consent change, `preloadConsent()` or clear.
- Not supported: `SFSafariViewController`, `ASWebAuthenticationSession` and webview-to-native sharing.

### Google Consent Mode

`googleConsentMode` on `SPGDPRConsent` is `nil`. Didomi pushes the Google Consent Mode values to Firebase itself.

## 5. Supported regulations and limits

| Didomi regulation | Reported in `SPUserData` |
|---|---|
| GDPR | `gdpr`. Also `globalcmp`, once the user has consent, when the notice has neither TCF nor GPP. |
| Legacy CCPA (`ccpa`) | `ccpa`. |
| CPRA and the other US state laws (`vcdpa`, `cpa`, `ctdpa`, `ucpa`, `dpdpa`, `fdbr`, `icdpa`, `incdpa`, `kcdpa`, `mcdpa`, `mncdpa`, `modpa`, `ndpa`, `nhpa`, `njdpa`, `ocpa`, `ridtppa`, `tdpsa`, `tipa`) | `usnat` (never `ccpa`). Also `globalcmp`, once the user has consent, when the notice is mixed and GPP has no USNat section (id 7). |
| Custom regulation | `globalcmp`. |
| None / any other | nothing. |

**Legacy CCPA.** Unlike on Android, the iOS Example app and its UI tests render and exercise a legacy `ccpa` notice from a local Didomi configuration (`SourcepointConfigCCPA.json`), including the migration of a Sourcepoint CCPA state. It has **not** been checked with a Didomi-hosted configuration, and Didomi deprecates the regulation in favor of CPRA: prefer `cpra` or another US state law, reported in `usnat`.

**TCF keys with a local configuration (testing note).** Didomi enables the TCF only on debug builds of its SDK or when the configuration was downloaded from Didomi. With `configFileName` on a release Didomi SDK no TC string is produced (the specs do not assert `euconsent` for this reason) and the `IABTCF_*` keys are not written. Production apps use the Didomi-hosted configuration and are not affected.

**GPP.** `gppData` and `consentStrings` are read as stored from the `IABGPP_*` keys Didomi writes to `UserDefaults` (`IABGPP_HDR_*`, `IABGPP_GppSID`, `IABGPP_<id>_String`), never parsed or re-encoded. They are empty when Didomi has no GPP string for the user. `consentStrings` names the US sections 7 to 23 (`usnat`, `usca`, ...). The `ccpa` consent's `uspstring` comes from section 6 (`IABGPP_6_String`) if there is one, else from `IABUSPrivacy_String`.

**Preferences.** Didomi has a single preferences screen; the `preferences` campaign is never reported.

## 6. `SPUserData` differences

`userData` is built from Didomi's current user status every time it is read (`onConsentReady`, `onSPFinished`, the property).

- **Only the regulation that applies to the user is filled** (the legacy SDK returned every configured campaign). Each filled campaign has `applies == true`. `preferences` is always `nil`.
- Before the user made a choice the campaign is an empty consent that applies.
- **GDPR.** `uuid` is Didomi's user id. `vendorGrants` has one entry per vendor Didomi knows, including rejected ones (`granted: false`), keyed by the Sourcepoint vendor id (the Didomi id when the vendor has no Sourcepoint id); `purposeGrants` only list purposes that have a Sourcepoint id. `euconsent` is Didomi's TC string, `tcfData` has the `IABTCF_*` values (`IABTCF_gdprApplies` is always `1`). `dateCreated` is Didomi's creation date, `expirationDate` is the last update plus one year. `acceptedVendors`, `acceptedCategories`, `acceptedLegIntVendors`, `acceptedLegIntCategories` and `acceptedSpecialFeatures` are filled and sorted. `webConsentPayload` and `childPmId` are `nil`, and `preloadConsent` does not need them: it shares the consent through Didomi (see [Sharing consent with a `WKWebView`](#sharing-consent-with-a-wkwebview)).
- **CCPA / US states / Global CMP.** `ccpa` lists the rejected vendors and categories and the status (`RejectedNone`, `RejectedSome`, `RejectedAll`). `usnat` and `globalcmp` list every vendor and category Didomi requires that has a Sourcepoint id, with `consented == false` when there is no choice. The granular statuses (sell, share, sensitive data, GPC) are not available.
- **Consent status.** `consentStatus` is derived from the vendors and purposes. `granularStatus.previousOptInAll` and `defaultConsent` are `false`.
- **Purposes** are reported by their Sourcepoint id (`namespaces.sp`). This needs a Didomi configuration whose purposes carry it.
- Dates: Didomi's creation date is kept when consent was migrated from Sourcepoint.

## 7. Existing users

The wrapper does no migration itself. Didomi migrates the state the Sourcepoint SDK keeps in `UserDefaults` (`sp.state`) at its first initialization, when it holds no consent of its own: for the regulation that applies to the user (GDPR, legacy CCPA, USNat), with Global CMP used as the fallback for notices without a framework. The original creation date is kept.

- **Verified** (`SPDidomiMigrationSpec`, local configurations): accept-all and reject-all states of GDPR, CCPA and USNat migrate without a notice: `onSPUIReady` is not called, `onConsentReady` and `onSPFinished` are called once each with the migrated `SPUserData`, and the creation date is the original one.
- **Expired or invalid consent: not verified on iOS.** The Android SDK documents that Didomi ignores expired Sourcepoint consent and asks the user again. On iOS no spec covers it, and in the Didomi sources checked (`use_globalcmp_fallback`) the migrator keeps the Sourcepoint timestamps (`created` and `updated` from `dateCreated`); whether the consent still counts is then up to Didomi's own duration rule (`shouldUserStatusBeCollected()`). `userData` reports no consent data (an empty consent) whenever Didomi says the user status has to be collected. Treat "expired users are asked again" as the expected behaviour, not a guarantee.
- The migration depends on the Didomi build in use.
- The migration of consent stored by pre-7.x versions of this SDK is not part of the Didomi-backed SDK: it needed the account and property ids that are no longer configured.

## 8. tvOS

**Unverified.** `SPDidomiConsentManager` has not been built, run or tested on tvOS: no tvOS example app, UI test or spec uses it (`TVOSExampleApp` still uses `SPConsentManager`), and Didomi has separate tvOS targets whose UI this wrapper was not written against (it relies on Didomi's manual UI mode, `handleConsentUIAutomatically = false`). Do not use the Didomi-backed SDK on tvOS until this is checked. Android is documented to support its TV with Didomi's TV notice; there is no iOS counterpart yet.

## 9. Differences with the Android SDK

| Area | iOS (`SPDidomiConsentManager`) | Android (`SpConsentLib`) |
|---|---|---|
| Message timeout default | 30 s (`messageTimeoutInSeconds`, `<= 0` disables) | 5 s in the config builder (`messageTimeout`, ms) |
| `onMessageInactivityTimeout` | Never called | Opt-in through `DidomiConfig.messageInactivityTimeoutMillis` |
| Preferences API | The legacy per-campaign methods, with `id` and `tab` ignored. No no-argument method | `loadPrivacyManager()` without arguments; the old overloads are deprecated |
| Legacy CCPA | Notice rendered and exercised from a local configuration (not checked with a hosted one) | Not usable (Didomi's web UI has no `ccpa` module) |
| Unknown custom consent ids | Skipped silently, handler still called | Reported through `onError` |
| Custom consent before Didomi is ready | Queued | `onError`, nothing queued |
| Custom consent id fallback | Didomi id only for entities without a Sourcepoint id | Sourcepoint id first, then any Didomi id |
| Errors and `cleanUserDataOnError` | Any error wipes the consent, network errors and timeouts included | Network-related errors (init, load, timeout, offline) never wipe |
| Initialization failure | Not retried by later loads | Retried by the next `loadMessage` / `loadPrivacyManager` |
| Several instances | Every manager re-initializes the Didomi singleton and receives every event | One process-wide integration; callbacks go to the library that acted last |
| Replaced `loadMessage` | Silent | `onError` for a replaced request of another kind or owner |
| Language | Fixed at initialization | Fixed by the config; `languageCode` in `DidomiConfig` takes precedence |
| `onSPFinished` after a choice | Called when no UI is left on screen, dropped if the UI is still presented about 2.5 s after Didomi finished | Held until Didomi saved the consent (at most 2 s) |
| `onAction` | `AcceptAll`, `RejectAll`, `SaveAndExit` only | Also `SHOW_OPTIONS`, `MSG_CANCEL`, `PM_DISMISS`, and inferred actions for US notices |
| Host requirement | Any `UIViewController` can present Didomi's UI | The Activity must be a `FragmentActivity` |
| tvOS / Android TV | Unverified | Supported with Didomi's TV notice |

---

# Migrating from 7.x to 7.5.0
With version `7.5.0` you are now able to support [USNat](https://github.com/InteractiveAdvertisingBureau/Global-Privacy-Platform/blob/main/Core/CMP%20API%20Specification.md#in-app-details) campaigns on your app.

Provided your property on Sourcepoint portal contains a _U.S. MultiState Privacy Compliance_ campaign (also sometimes referred to USNat or GPP), adding support to it in your app should be effortless:

1. Replace `ccpa` campaign with `usnat`

```diff
// constructor
SPConsentManager(
    accountId: 123,
    propertyId: 123
    propertyName: try! SPPropertyName("myPropertyName"),
    campaigns: SPCampaigns(
-        ccpa: SPCampaign(),
+        usnat: SPCampaign()
    ),
    delegate: self
)
```

2. Replace the call to `loadCCPAPrivacyManager` with `loadUSNatPrivacyManager`.

The SDK will automatically detect local data and, if the user has opted-out on CCPA, it'll transition that opt-out signal to the new usnat legislation. If you're migrating from an older version of the SDK (i.e. <7.5) and you make use of authenticated consent with CCPA, you'll need to perform one extra step:

3. (Optional) make sure to set the following flag `usnat: SPCampaign(transitionCCPAAuth: true)`. This ensures the SDK transitions CCPA opted-out consent to the new usnat legislation, even on a new app install.

For more information regarding USNat and how to setup it, make sure to check our [help articles](https://docs.sourcepoint.com/hc/en-us/search?utf8=✓&query=usnat).


# Migrating from v6 to v7
We worked hard to keep the public API as close as possible to the previous version in order to keep your migration effort to a minimum.
```diff
// constructor
SPConsentManager(
    accountId: 123,
+   propertyId: 123
    propertyName: try! SPPropertyName("myPropertyName"),
-   campaignsEnv: .Public, // optional - Public by default
    campaigns: SPCampaigns(
        gdpr: SPCampaign(),   // optional
        ccpa: SPCampaign(),   // optional
        ios14: SPCampaign(),  // optional
+       environment: .Public  // optional - .Public by default
    ),
    delegate: self
)
```
And that's it!

**Notice:** the internal data structure kept by the SDK in the `UserDefaults` has changed. If your app relied on data that was not publicly available through the `SPDelegate` protocol, you might face some issues. That does not impact the data described by the [TCF spec](https://github.com/InteractiveAdvertisingBureau/GDPR-Transparency-and-Consent-Framework/blob/master/TCFv2/IAB%20Tech%20Lab%20-%20CMP%20API%20v2.md#in-app-details) (ie. data keyed and prefixed by `IABTCF_`).

### Passing consent between webview and native

Historically, when using Sourcepoint's iOS SDK v6, passing consent between native and webview portions of an app was handled by implementing authenticated consent.

In iOS SDK v7, the authenticated consent workflow for passing consent between native and webview portions of an app is deprecated and replaced by the following `WKWebView` implementation.

#### Sharing consent with a `WKWebView`

After going through the message and consent flow (ie. after `onConsentReady`) the SDK will store the consent data in the `UserDefaults`. That data can then be injected into `WKWebView`s so the web portion of your app doesn't show a consent dialog and it'll contain the same consent data as the native part.

Example:

```swift
// somewhere earlier in your app's lifecycle
var userConsents: SPUserData?

func onSPFinished(userData: SPUserData) {
    userConsents = userData
}

let webview = WKWebView()
if let userConsents = userConsents {
    webview.load(URLRequest(URL(string: "https://my-url.com/?_sp_pass_consent=true")!))
    webview.preloadConsent(from: userConsents)
} else {
    webview.load(URLRequest(URL(string: "https://my-url.com/")!)) // load url without _sp_pass_consent=true
}
```

A few remarks:

1. The web content being loaded (web property) needs to share the same vendor list as the app.
2. The vendor list's consent scope needs to be set to _Shared Site_ instead of _Single Site_
3. Your web content needs to be loaded (or loading) on the webview and our [web SDK](https://docs.sourcepoint.com/hc/en-us/articles/8073421891091-GDPR-TCF-and-U-S-Privacy-CCPA-implementation-guide-web-) should be included in it. Furthermore, you need to add the query param `_sp_pass_consent=true` to your URL, this will signal to Sourcepoint's web SDK it needs to wait for the consent data to be injected from the native code, instead of immediately querying it from our servers.

# Migrating from v5 to v6 (Unified SDK)
In this guide we will cover how to migrate your app to the latest version of Sourcepoint's SDK (v6). While this migration means more work for you, it also allows for multiple improvements. Below are some reasons to migrate to the latest version of our SDK:

1. Your organization no longer needs to integrate with multiple SDKs! The latest version of our SDK supports CCPA, GDPR and ATT pre-prompt message.
2. No longer instantiate a `UIViewController` if there is no message being displayed.
3. End-users will see a message faster by removing one network call (down from 3 to 2).

>**Note:** In addition to the technical migration below, you will also need to enable the **Multi-Campaign** toggle for the app property within the Sourcepoint portal.

## Initialisation:

**Previous version**:
```swift
lazy var consentViewController: GDPRConsentViewController = { return GDPRConsentViewController(
    accountId: 22,
    propertyId: 7639,
    propertyName: try! GDPRPropertyName("tcfv2.mobile.webview"),
    PMId: "122058",
    campaignEnv: .Public,
    consentDelegate: self
)}()
```
**v6 (Unified SDK)**:
```swift
lazy var consentManager: SPConsentManager = { SPConsentManager(
    accountId: 22,
    propertyName: try! SPPropertyName("mobile.multicampaign.demo"),
    campaigns: SPCampaigns(
        gdpr: SPCampaign()
    ),
    delegate: self
)}()
```

* `GDPRConsentViewController` has been renamed to `SPConsentManager`. We no longer instantiate a `UIViewController` unless there is a message to be displayed.
* `SPCampaigns` will accept up to 3 campaigns: `gdpr`, `ccpa`, and `ios14` (ATT pre-prompt). They are all of the type `SPCampaign` and are all optional.
* `propertyId` is no longer required.
* `PMId` has been moved to `.loadGDPRPrivacyManager` or `.loadCCPAPrivacyManager`. See below.

## Load Privacy Manager:
**Previous version**:
```swift
.loadPrivacyManager()
```
**v6 (Unified SDK)**:
```swift
.loadGDPRPrivacyManager(withId: String, tab: SPPrivacyManagerTab)
// or
.loadCCPAPrivacyManager(withId: String, tab: SPPrivacyManagerTab)
```

## Delegate methods

### `gdprConsentUIWillShow()`
Changed to:
```swift
onSPUIReady(_ controller: UIViewController)
```
The `onSPUIReady` might be called multiple times, one for each message returned by the scenario.

***

### `onAction(_ action: GDPRAction)`
**v6 (Unified SDK)**:
```swift
onAction(_ action: SPAction, from controller: UIViewController)
```
The `onAction` method hasn't changed much apart from having on extra parameter indicating the `ViewController` in which the user took that action.

***

### `consentUIDidDisappear()`
**v6 (Unified SDK)**:
```swift
onSPUIFinished(_ controller: UIViewController)
```
The `onSPUIFinished` might be called multiple times, one for each message that needs to be removed from View stack.

***

### `onConsentReady(gdprUUID: GDPRUUID, userConsent: GDPRUserConsent)`
**v6 (Unified SDK)**:
```swift
onConsentReady(consents: SPUserData) {
```
* The SDK _might_ call the method `onConsentReady` multiple times (if there are multiple messages being displayed one after the other) however this is not very likely to happen since a real world scenario should not return a CCPA and a GDPR message in the same end-user journey.
* We have incorporated all consent data into `SPUserData`, composed of `gdpr: SPGDPRConsent?` and `ccpa: SPCCPAConsent?` attributes. Note those attributes are optional since an end-user might only have consent on a single legislation or even none (depending on which campaigns are set up).

***

### `onError(error: GDPRConsentViewControllerError)`
**v6 (Unified SDK)**:
```swift
onError(error: SPError)
```
