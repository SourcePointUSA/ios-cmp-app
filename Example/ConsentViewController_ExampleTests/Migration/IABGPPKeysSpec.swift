//
//  IABGPPKeysSpec.swift
//  ConsentViewController_ExampleTests
//
//  GPP data is read from the `IABGPP_*` keys of the GPP spec that Didomi saves, nothing is parsed or re-encoded.
//

@testable import ConsentViewController
import Foundation
import Nimble
import Quick

class IABGPPKeysSpec: QuickSpec {
    override class func spec() {
        describe("IABDataBuilder GPP keys") {
            var defaults: UserDefaults!
            let suite = "IABGPPKeysSpec"

            beforeEach {
                UserDefaults.standard.removePersistentDomain(forName: suite)
                defaults = UserDefaults(suiteName: suite)
            }

            afterEach {
                defaults.removePersistentDomain(forName: suite)
            }

            func saveUSNatAndUSP() {
                defaults.set("1", forKey: "IABGPP_HDR_Version")
                defaults.set("6_7", forKey: "IABGPP_HDR_Sections")
                defaults.set("DBACNYA~1YNN~BVQqAAAAAgA", forKey: "IABGPP_HDR_GppString")
                defaults.set("7", forKey: "IABGPP_GppSID")
                defaults.set("1YNN", forKey: "IABGPP_6_String")
                defaults.set("BVQqAAAAAgA", forKey: "IABGPP_7_String")
                defaults.set(1, forKey: "IABGPP_USNAT_Version")
                defaults.set(2, forKey: "IABGPP_USNAT_SaleOptOut")
                defaults.set("0_0", forKey: "IABGPP_USNAT_KnownChildSensitiveDataConsents")
            }

            it("exposes the spec keys as stored") {
                saveUSNatAndUSP()
                let data = IABDataBuilder.buildGPPData(from: defaults).objectValue
                expect(data).to(equal([
                    "IABGPP_HDR_Version": .string("1"),
                    "IABGPP_HDR_Sections": .string("6_7"),
                    "IABGPP_HDR_GppString": .string("DBACNYA~1YNN~BVQqAAAAAgA"),
                    "IABGPP_GppSID": .string("7"),
                    "IABGPP_6_String": .string("1YNN"),
                    "IABGPP_7_String": .string("BVQqAAAAAgA"),
                    "IABGPP_USNAT_Version": .number(1),
                    "IABGPP_USNAT_SaleOptOut": .number(2),
                    "IABGPP_USNAT_KnownChildSensitiveDataConsents": .string("0_0")
                ]))
            }

            it("leaves out the keys of sections an earlier save left behind") {
                saveUSNatAndUSP()
                defaults.set("BAAAAAAAAAA", forKey: "IABGPP_8_String")
                defaults.set(1, forKey: "IABGPP_USCA_Version")
                defaults.set(1, forKey: "IABGPP_TCFEU2_Version")
                let keys = Set(IABDataBuilder.buildGPPData(from: defaults).objectValue?.keys ?? [:].keys)
                expect(keys).toNot(contain("IABGPP_8_String"))
                expect(keys).toNot(contain("IABGPP_USCA_Version"))
                expect(keys).toNot(contain("IABGPP_TCFEU2_Version"))
                expect(IABDataBuilder.gppSectionStrings(from: defaults)).to(equal([6: "1YNN", 7: "BVQqAAAAAgA"]))
            }

            it("keeps Didomi's regulation copies and bookkeeping out") {
                saveUSNatAndUSP()
                defaults.set("DBABLA~BVQqAAAAAgA", forKey: "IABGPP_HDR_GppString_CPRA")
                defaults.set("BVQqAAAAAgA", forKey: "IABGPP_7_String_CPRA")
                defaults.set(["IABGPP_HDR_GppString"], forKey: "Didomi_IABGPP_StorageKeys")
                defaults.set("1", forKey: "IABGPP_USNAT_Version_CPRA")
                defaults.set("x", forKey: "IABGPP_USNAT_Version_extra")
                defaults.set("x", forKey: "IABGPP_7x_String")
                defaults.set("x", forKey: "IABGPP__String")
                let keys = Set(IABDataBuilder.buildGPPData(from: defaults).objectValue?.keys ?? [:].keys)
                expect(keys).to(equal([
                    "IABGPP_HDR_Version", "IABGPP_HDR_Sections", "IABGPP_HDR_GppString",
                    "IABGPP_GppSID", "IABGPP_6_String", "IABGPP_7_String",
                    "IABGPP_USNAT_Version", "IABGPP_USNAT_SaleOptOut", "IABGPP_USNAT_KnownChildSensitiveDataConsents"
                ]))
            }

            it("maps section strings and sections in force") {
                saveUSNatAndUSP()
                expect(IABDataBuilder.gppSectionStrings(from: defaults)).to(equal([6: "1YNN", 7: "BVQqAAAAAgA"]))
                expect(IABDataBuilder.gppSectionIdsInForce(from: defaults)).to(equal(["7"]))
            }

            it("reads several sections in force") {
                saveUSNatAndUSP()
                defaults.set("2_6", forKey: "IABGPP_GppSID")
                expect(IABDataBuilder.gppSectionIdsInForce(from: defaults)).to(equal(["2", "6"]))
            }

            it("is empty before Didomi saved anything") {
                expect(IABDataBuilder.buildGPPData(from: defaults)).to(equal(SPJson()))
                expect(IABDataBuilder.gppSectionStrings(from: defaults)).to(beEmpty())
                expect(IABDataBuilder.gppSectionIdsInForce(from: defaults)).to(beEmpty())
            }

            it("is empty without a GPP string, whatever other keys are left") {
                defaults.set("7", forKey: "IABGPP_GppSID")
                defaults.set("BVQqAAAAAgA", forKey: "IABGPP_7_String")
                expect(IABDataBuilder.buildGPPData(from: defaults)).to(equal(SPJson()))
                expect(IABDataBuilder.gppSectionIdsInForce(from: defaults)).to(beEmpty())
            }

            it("passes numbers through") {
                saveUSNatAndUSP()
                defaults.set(1, forKey: "IABGPP_HDR_Version")
                expect(IABDataBuilder.buildGPPData(from: defaults).objectValue?["IABGPP_HDR_Version"]).to(equal(.number(1)))
            }
        }
    }
}
