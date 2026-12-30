import Foundation
import XCTest
import FearlessWalletConnect
@testable import fearless

final class ReleaseLintWireCompatibilityTests: XCTestCase {
    func testBuiltInWalletConnectRedirectSatisfiesPinnedSdkAndPreservesWireMetadata() throws {
        let metadata = AppMetadata.createFearlessMetadata()
        let redirect = try XCTUnwrap(metadata.redirect)
        XCTAssertEqual(redirect.native, "fearless://")
        XCTAssertNil(redirect.universal)
        XCTAssertEqual(redirect.linkMode, false)
        XCTAssertEqual(metadata.name, "Fearless wallet")
        XCTAssertEqual(metadata.description, "Defi wallet")
        XCTAssertEqual(metadata.url, "https://fearlesswallet.io")
        XCTAssertEqual(metadata.icons, [
            "https://raw.githubusercontent.com/soramitsu/fearless-iOS/master/remote-config/production/icons/FW%20icon%20128.png"
        ])
        XCTAssertEqual(AppMetadata.createFearlessMetadata(), metadata)
    }

    func testLegacyTonWireExpiryKeyPreservesRequestFields() throws {
        let sender = "0:" + String(repeating: "11", count: 32)
        let data = try JSONSerialization.data(withJSONObject: [
            "valid_until": 4000,
            "network": "-3",
            "from": sender,
            "messages": [[
                "address": sender,
                "amount": "123456789",
                "payload": "opaque-payload",
                "stateInit": "opaque-state-init"
            ]]
        ])
        let request = try LegacyTonConnectTransactionParameters.decode(
            data, sender: sender, network: "-3", now: 3999
        )
        XCTAssertEqual(request.validUntil, 4000)
        XCTAssertEqual(request.network, "-3")
        XCTAssertEqual(request.from, sender)
        XCTAssertEqual(request.messages.count, 1)
        XCTAssertEqual(request.messages.first?.address, sender)
        XCTAssertEqual(request.messages.first?.amount, "123456789")
        XCTAssertEqual(request.messages.first?.payload, "opaque-payload")
        XCTAssertEqual(request.messages.first?.stateInit, "opaque-state-init")
    }

    func testSwiftPropertyNameCannotReplaceRequiredWireExpiryKey() {
        let data = Data(#"{"validUntil":4000,"messages":[]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(LegacyTonConnectTransactionParameters.self, from: data)) { error in
            guard case let DecodingError.keyNotFound(key, _) = error else {
                return XCTFail("Expected the unchanged required wire key")
            }
            XCTAssertEqual(key.stringValue, "valid_until")
        }
    }

    func testLegacyTonWireExpiryBoundaryRemainsExclusive() throws {
        let sender = "0:" + String(repeating: "11", count: 32)
        let data = try JSONSerialization.data(withJSONObject: [
            "valid_until": 4000,
            "messages": [["address": sender, "amount": "1"]]
        ])
        XCTAssertNoThrow(try LegacyTonConnectTransactionParameters.decode(
            data, sender: sender, network: "-3", now: 3999
        ))
        XCTAssertThrowsError(try LegacyTonConnectTransactionParameters.decode(
            data, sender: sender, network: "-3", now: 4000
        )) { error in
            guard let legacyError = error as? LegacyTonConnectError else {
                return XCTFail("Expected a TON request error")
            }
            guard case .expiredRequest = legacyError else {
                return XCTFail("Expected expiry at the exact boundary")
            }
        }
    }
}
