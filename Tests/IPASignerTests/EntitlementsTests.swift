import XCTest
@testable import IPASigner

final class EntitlementsTests: XCTestCase {
    func testExpandWildcardEntitlements() {
        let profileEntitlements: [String: Any] = [
            "application-identifier": "E7W6597ZYH.*",
            "com.apple.developer.team-identifier": "E7W6597ZYH",
            "get-task-allow": true,
            "keychain-access-groups": ["E7W6597ZYH.*", "com.apple.token"]
        ]

        let expanded = IPASignerService.expandEntitlements(
            profileEntitlements: profileEntitlements,
            teamID: "E7W6597ZYH",
            bundleID: "com.huami.facet"
        )

        XCTAssertEqual(expanded["application-identifier"] as? String, "E7W6597ZYH.com.huami.facet")
        XCTAssertEqual(expanded["com.apple.developer.team-identifier"] as? String, "E7W6597ZYH")
        XCTAssertEqual(expanded["get-task-allow"] as? Bool, true)
        XCTAssertEqual(expanded["keychain-access-groups"] as? [String], ["E7W6597ZYH.com.huami.facet"])
    }

    func testPreserveExplicitAppIdentifier() {
        let profileEntitlements: [String: Any] = [
            "application-identifier": "E7W6597ZYH.com.example.fixed",
            "com.apple.developer.team-identifier": "E7W6597ZYH"
        ]

        let expanded = IPASignerService.expandEntitlements(
            profileEntitlements: profileEntitlements,
            teamID: "E7W6597ZYH",
            bundleID: "com.example.fixed"
        )

        XCTAssertEqual(expanded["application-identifier"] as? String, "E7W6597ZYH.com.example.fixed")
    }

    func testRebasedExtensionBundleID() {
        let rebased = IPASignerService.rebasedExtensionBundleID(
            extensionBundleID: "com.huami.facet.Widgets",
            oldMainBundleID: "com.huami.facet",
            newMainBundleID: "com.garenge.facet"
        )
        XCTAssertEqual(rebased, "com.garenge.facet.Widgets")
    }

    func testParseKeychainIdentities() {
        let sample = """
          1) 7092967F9C5D6DAC8E3960EFC81827245223B8F2 "Apple Development: ZHANGPENG LIU (748ATC8TMA)"
          2) C5834AB5C629CF98C829FF765011D973A775EF4F "Developer ID Application: ZHANGPENG LIU (E7W6597ZYH)"
             2 valid identities found
        """
        let list = KeychainService.parseIdentities(from: sample)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].sha1, "7092967F9C5D6DAC8E3960EFC81827245223B8F2")
        XCTAssertEqual(list[0].name, "Apple Development: ZHANGPENG LIU (748ATC8TMA)")
    }

    func testParseTeamAndPersonalCertificateMetadata() {
        let teamOutput = """
        sha1 Fingerprint=25:EC:C2:2B:D8:BA:CA:CC:D7:54:49:D2:55:7E:AF:18:81:6F:D3:31
        subject=
            UID=YC3TN45ERQ
            CN=Apple Development: ZHANGPENG LIU (UQZMWUB6BY)
            OU=56Y754UX33
            O=Pylon Technologies Co., Ltd.
            C=US
        notAfter=May 13 06:27:37 2027 GMT
        """
        let teamMeta = KeychainService.parseCertificateMetadata(from: teamOutput)
        XCTAssertNotNil(teamMeta)
        let teamCert = KeychainService.buildEnrichedIdentity(
            sha1: teamMeta!.sha1,
            fallbackName: teamMeta!.commonName,
            metadata: teamMeta!
        )
        XCTAssertFalse(teamCert.isPersonal)
        XCTAssertEqual(teamCert.organization, "Pylon Technologies Co., Ltd.")
        XCTAssertEqual(teamCert.teamID, "56Y754UX33")
        XCTAssertEqual(teamCert.displayLabel, "Apple Development: ZHANGPENG LIU (UQZMWUB6BY) (Pylon Technologies Co., Ltd.)")

        let personalOutput = """
        sha1 Fingerprint=70:92:96:7F:9C:5D:6D:AC:8E:39:60:EF:C8:18:27:24:52:23:B8:F2
        subject=
            UID=YC3TN45ERQ
            CN=Apple Development: ZHANGPENG LIU (748ATC8TMA)
            OU=E7W6597ZYH
            O=ZHANGPENG LIU
            C=US
        notAfter=Nov  4 06:04:05 2027 GMT
        """
        let personalMeta = KeychainService.parseCertificateMetadata(from: personalOutput)
        XCTAssertNotNil(personalMeta)
        let personalCert = KeychainService.buildEnrichedIdentity(
            sha1: personalMeta!.sha1,
            fallbackName: personalMeta!.commonName,
            metadata: personalMeta!
        )
        XCTAssertTrue(personalCert.isPersonal)
        XCTAssertEqual(personalCert.displayLabel, "Apple Development: ZHANGPENG LIU (748ATC8TMA) (ZHANGPENG LIU · 个人)")
    }

    func testTimestampedOutputFileName() {
        let ipaURL = URL(fileURLWithPath: "/tmp/Facet_0.2.5.ipa")
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 17
        comps.hour = 17
        comps.minute = 55
        comps.second = 23
        let date = Calendar.current.date(from: comps)!

        XCTAssertEqual(
            IPASignerService.defaultOutputFileName(for: ipaURL, date: date),
            "Facet_0.2.5_resigned_20261217_175523.ipa"
        )
        XCTAssertEqual(
            IPASignerService.normalizedIPAFileName("", for: ipaURL, date: date),
            "Facet_0.2.5_resigned_20261217_175523.ipa"
        )
        XCTAssertEqual(
            IPASignerService.normalizedIPAFileName("MyCustomApp", for: ipaURL, date: date),
            "MyCustomApp.ipa"
        )
        XCTAssertEqual(
            IPASignerService.normalizedIPAFileName("MyCustomApp.ipa", for: ipaURL, date: date),
            "MyCustomApp.ipa"
        )
    }
}
