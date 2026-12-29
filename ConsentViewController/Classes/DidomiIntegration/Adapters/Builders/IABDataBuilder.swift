//
//  IABDataBuilder.swift
//  ConsentViewController
//
//  Created by Claude on 27/08/2026.
//

import Foundation

/// In-app key names of the GPP CMP API spec.
/// - SeeAlso: https://github.com/InteractiveAdvertisingBureau/Global-Privacy-Platform/blob/main/Core/CMP%20API%20Specification.md#in-app-key-names
enum IABGPPKeys {
    static let version = "IABGPP_HDR_Version"
    static let sections = "IABGPP_HDR_Sections"
    static let gppString = "IABGPP_HDR_GppString"
    static let sectionsInForce = "IABGPP_GppSID"
    static let usPrivacySectionId = 6

    private static let fixed: Set<String> = [version, sections, gppString, sectionsInForce]

    /// Section key prefixes of the spec: `IABGPP_<prefix>_<Field>`, by section id
    static let sectionPrefixes: [Int: String] = [
        2: "TCFEU2", 5: "TCFCA", 7: "USNAT", 8: "USCA", 9: "USVA", 10: "USCO", 11: "USUT", 12: "USCT", 13: "USFL",
        14: "USMT", 15: "USOR", 16: "USTX", 17: "USDE", 18: "USIA", 19: "USNE", 20: "USNH", 21: "USNJ", 22: "USTN",
        23: "USMN"
    ]

    /// Ids listed in `IABGPP_HDR_Sections` (underscore separated)
    static func sectionIds(inHeader value: Any?) -> Set<Int> {
        Set(((value as? String) ?? "").split(separator: "_").compactMap { Int($0) })
    }

    /// The spec keys that belong to the sections in `IABGPP_HDR_Sections`: the 4 fixed keys, `IABGPP_<id>_String`
    /// and the per section fields `IABGPP_<PREFIX>_<Field>`. Spec field names have no underscore, which leaves out
    /// Didomi's regulation-suffixed copies (`IABGPP_USNAT_Gpc_GDPR`).
    static func isSpecKey(_ key: String, sectionIds ids: Set<Int>) -> Bool {
        if fixed.contains(key) { return true }
        if let id = sectionId(fromKey: key) { return ids.contains(id) }
        return ids.contains { id in
            guard let prefix = sectionPrefixes[id] else { return false }
            let start = "IABGPP_\(prefix)_"
            guard key.hasPrefix(start) else { return false }
            let field = key.dropFirst(start.count)
            return !field.isEmpty && field.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
    }

    /// `IABGPP_<digits>_String` -> `<digits>`
    static func sectionId(fromKey key: String) -> Int? {
        let prefix = "IABGPP_", suffix = "_String"
        guard key.hasPrefix(prefix), key.hasSuffix(suffix), key.count > prefix.count + suffix.count else { return nil }
        let digits = key.dropFirst(prefix.count).dropLast(suffix.count)
        return digits.allSatisfy { $0.isASCII && $0.isNumber } ? Int(digits) : nil
    }
}

enum IABDataBuilder {
    static func buildTCFData() -> SPJson {
        buildIABData(prefix: "IABTCF_")
    }

    /// The GPP data Didomi saved, as the `IABGPP_*` keys of the GPP spec, exactly as stored.
    /// Empty if Didomi has no GPP string for the user.
    static func buildGPPData(from defaults: UserDefaults = .standard) -> SPJson {
        let data = gppEntries(from: defaults).compactMap { key, value -> (SPJson.Key, SPJson)? in
            guard let json = try? SPJson(value) else { return nil }
            return (SPJson.Key(key), json)
        }
        return .object(Dictionary(uniqueKeysWithValues: data))
    }

    /// Section strings (`IABGPP_<id>_String`) by section id. Empty if Didomi has no GPP string for the user.
    static func gppSectionStrings(from defaults: UserDefaults = .standard) -> [Int: String] {
        var strings: [Int: String] = [:]
        for (key, value) in gppEntries(from: defaults) {
            guard let id = IABGPPKeys.sectionId(fromKey: key), let string = value as? String else { continue }
            strings[id] = string
        }
        return strings
    }

    /// Ids of the sections in force (`IABGPP_GppSID`, underscore separated). Empty if Didomi has no GPP string.
    static func gppSectionIdsInForce(from defaults: UserDefaults = .standard) -> [String] {
        let sid = gppEntries(from: defaults)[IABGPPKeys.sectionsInForce] as? String
        return (sid ?? "").split(separator: "_").map(String.init)
    }

    /// The only place the GPP keys are read. Selects the keys of the spec explicitly: Didomi also keeps
    /// regulation-suffixed copies (`IABGPP_..._GDPR`) and `Didomi_IABGPP_StorageKeys*` bookkeeping that must not leak.
    /// Didomi clears these keys when the current regulation has no GPP, so no GPP string means no GPP data.
    private static func gppEntries(from defaults: UserDefaults) -> [String: Any] {
        let all = defaults.dictionaryRepresentation()
        guard let gppString = all[IABGPPKeys.gppString] as? String, !gppString.isEmpty else { return [:] }
        // Didomi never removes the section keys of an earlier save, so only the sections in the header count
        let ids = IABGPPKeys.sectionIds(inHeader: all[IABGPPKeys.sections])
        return all.filter { IABGPPKeys.isSpecKey($0.key, sectionIds: ids) }
    }

    private static func buildIABData(prefix: String) -> SPJson {
        let filteredData = UserDefaults.standard.dictionaryRepresentation()
            .filter { $0.key.hasPrefix(prefix) }
            .compactMap { key, value -> (SPJson.Key, SPJson)? in
                guard let json = try? SPJson(value) else { return nil }
                return (SPJson.Key(key), json)
            }

        return .object(Dictionary(uniqueKeysWithValues: filteredData))
    }
}
