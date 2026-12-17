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
}
