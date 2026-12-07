import XCTest
import Security
@testable import MiVoiceHCITransport

final class PolicyTests: XCTestCase {
    let fixtureCodeHash = "0123456789abcdef0123456789abcdef01234567"
    func testOnlyInstallationApprovedUserIsEligible() {
        let p = HCIClientPolicy(userID: 501, clientCodeHash: fixtureCodeHash)
        XCTAssertTrue(p.allows(userID: 501))
        XCTAssertFalse(p.allows(userID: 502))
        XCTAssertFalse(p.allows(userID: 0))
        XCTAssertNil(HCIClientPolicy(userID: 0, clientCodeHash: fixtureCodeHash).clientRequirement)
    }
    func testCodeHashAndIdentifierCannotInjectRequirements() {
        for invalid in ["", String(repeating: "a", count: 39), String(repeating: "a", count: 41), String(repeating: "g", count: 40), "\" or true", fixtureCodeHash.uppercased()] {
            XCTAssertNil(HCIClientPolicy(userID: 501, clientCodeHash: invalid).clientRequirement)
        }
        XCTAssertNil(HCIServiceIdentity.requirement(identifier: "other.app", codeHash: fixtureCodeHash))
    }
    func testRequirementsParseAndPinBothIdentifierAndHash() throws {
        for identifier in [HCIServiceIdentity.clientIdentifier, HCIServiceIdentity.helperIdentifier] {
            let string = try XCTUnwrap(HCIServiceIdentity.requirement(identifier: identifier, codeHash: fixtureCodeHash))
            var requirement: SecRequirement?
            XCTAssertEqual(SecRequirementCreateWithString(string as CFString, [], &requirement), errSecSuccess)
            XCTAssertNotNil(requirement)
            XCTAssertTrue(string.contains("identifier \"\(identifier)\" and cdhash"))
        }
    }
}
