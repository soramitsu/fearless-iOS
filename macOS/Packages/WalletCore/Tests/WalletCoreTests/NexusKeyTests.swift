import Foundation
import Testing
@testable import WalletCore

@Suite("Nexus key compatibility")
struct NexusKeyTests {
    @Test func legacyOptionsDefaultToEd25519AndUnknownAlgorithmsFailClosed() throws {
        let data = try JSONEncoder().encode(DerivationOptions.standard)
        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "nexusAlgorithm")
        let restored = try JSONDecoder().decode(DerivationOptions.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(restored.nexusAlgorithm == .ed25519)
        legacy["nexusAlgorithm"] = "ml-dsa-unknown"
        let unsupported = try JSONSerialization.data(withJSONObject: legacy)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(DerivationOptions.self, from: unsupported) }
    }

    @Test func explicitOptionsRoundTripAndMalformedKeysAreRejected() throws {
        for suite in NexusKeyAlgorithm.allCases {
            let options = DerivationOptions(nexusAlgorithm: suite)
            let data = try JSONEncoder().encode(options)
            #expect(try JSONDecoder().decode(DerivationOptions.self, from: data) == options)
        }
        for size in [31, 33, 100, 1952, 2592] {
            #expect(NexusKeyAlgorithm(publicKey: Data(repeating: 0, count: size)) == nil)
        }
        #expect(NexusKeyAlgorithm.forAddress(String(repeating: "a", count: 3121)) == nil)
    }
}
