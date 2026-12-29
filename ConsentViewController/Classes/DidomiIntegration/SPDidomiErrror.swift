//
//  SPDidomiErrror.swift
//  Pods
//
//  Created by Andre Herculano on 26/08/2026.
//

import Didomi
import Foundation

struct SPDidomiError: Error {
    var debugDescription: String?
    /// What Didomi says went wrong, used to classify the error (see `invalidatesLocalConsent`).
    let type: DidomiErrorEventType

    init(_ didomiErrorEvent: DidomiErrorEvent) {
        type = didomiErrorEvent.type
        debugDescription = """
            DidomiErrorEvent(
                -type: \(didomiErrorEvent.type),
                -descriptionText: \(didomiErrorEvent.descriptionText)
            )
        """
    }
}

extension SPDidomiError {
    /// Whether the error means the consent stored locally can no longer be trusted, which is the only case where
    /// `SPDidomiConsentManager.cleanUserDataOnError` removes it.
    ///
    /// None of Didomi's error events does: they report that the SDK could not start (configuration file, API key, missing
    /// state), that it was used before being ready or that a UI resource could not be loaded. The consent the user gave is
    /// still valid in all of them, so wiping it would turn a transient failure (typically no connectivity) into data loss.
    /// This is the same as the Android integration, where Didomi's error events never clean the user's data.
    /// The switch is exhaustive on purpose: a new Didomi error type has to be classified here.
    var invalidatesLocalConsent: Bool {
        switch type {
        case .nilProperty, .notReady, .failedAlready, .configFileError, .invalidApiKey, .errorLoadingUIResource: return false
        @unknown default: return false
        }
    }

    /// Whether the error means Didomi did not finish starting up. Unlike an invalid API key, which no retry can fix,
    /// these can be temporary (e.g. the configuration file could not be fetched while offline) and `initialize` can run again.
    var isRecoverableInitializationFailure: Bool {
        switch type {
        case .configFileError, .nilProperty: return true
        case .notReady, .failedAlready, .invalidApiKey, .errorLoadingUIResource: return false
        @unknown default: return false
        }
    }
}
