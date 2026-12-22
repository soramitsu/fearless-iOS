import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// The records that 1.0.1 and 1.0.2 left in activity.json. Both fixtures were
/// written by the record types and the encoder of those releases.
final class ReleasedActivityTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("released-\(UUID().uuidString)")
    private let words = Array(repeating: "abandon", count: 11) + ["about"]
    private let password = "Public-Test-Password-2026"
    /// The first record's time.
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let clock = Locked(Date(timeIntervalSinceReferenceDate: 800_000_000))
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }()

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func fixture(_ version: String, wallet: WalletID? = nil) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "activity-" + version, withExtension: "json"))
        guard let wallet else { return try Data(contentsOf: url) }
        return try Data(String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000001", with: wallet.description).utf8)
    }

    private func open() -> (EngineStore, NetworkServices) {
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: Self.session),
                                clock: { [clock] in clock.value })
        return (store, NetworkServices(store: store, session: Self.session, tracking: .impatient))
    }

    func testEveryReleasedRecordStillOpensAndOnlyAnUnsettledOneHolds() throws {
        for (version, count) in [("1.0.1", 8), ("1.0.2", 14)] {
            let rows = try JSONDecoder().decode([LocalTransfer].self, from: fixture(version))
            XCTAssertEqual(rows.count, count)
            for row in rows {
                XCTAssertNil(row.slot)
                XCTAssertNil(row.told)
                XCTAssertEqual(HoldRule.holds(row.item.status, told: row.told), row.item.status == .pending)
            }
            XCTAssertEqual(rows.map(\.item.status).filter { $0 == .success }.count, 1)
            XCTAssertEqual(rows.map(\.item.status).filter { $0 == .failed }.count, 1)
        }
    }

    /// The record type of 1.0.2, as it was released.
    private struct Record102: Codable {
        struct Mortality: Codable { let nonce: UInt32, birth: UInt64; var nextHeight: UInt64?, exhausted: Bool? }
        struct Validity: Codable { let slot: UInt64, lastValidBlockHeight: UInt64, sender: String?; var accountDeposit: UInt64? }
        struct Outpoint: Codable { let txid: String, vout: Int64 }
        var item: ActivityItem
        var mortality: Mortality?, solanaValidity: Validity?
        let bitcoinInputs: [Outpoint]?
        var bitcoinBroadcast: Data?
        enum CodingKeys: String, CodingKey { case mortality, solanaValidity, polkaswap, bitcoinInputs, bitcoinBroadcast }

        init(from decoder: Decoder) throws {
            item = try ActivityItem(from: decoder)
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            if item.direction == .other, try fields.decodeIfPresent(Bool.self, forKey: .polkaswap) == true { item.direction = .swap }
            solanaValidity = try fields.decodeIfPresent(Validity.self, forKey: .solanaValidity)
            mortality = try fields.decodeIfPresent(Mortality.self, forKey: .mortality)
            bitcoinInputs = try fields.decodeIfPresent([Outpoint].self, forKey: .bitcoinInputs)
            bitcoinBroadcast = try fields.decodeIfPresent(Data.self, forKey: .bitcoinBroadcast)
        }

        func encode(to encoder: Encoder) throws {
            var stored = item
            var fields = encoder.container(keyedBy: CodingKeys.self)
            if item.direction == .swap {
                stored.direction = .other
                try fields.encode(true, forKey: .polkaswap)
            }
            try stored.encode(to: encoder)
            try fields.encodeIfPresent(solanaValidity, forKey: .solanaValidity)
            try fields.encodeIfPresent(mortality, forKey: .mortality)
            try fields.encodeIfPresent(bitcoinInputs, forKey: .bitcoinInputs)
            try fields.encodeIfPresent(bitcoinBroadcast, forKey: .bitcoinBroadcast)
        }
    }

    func testAReleasedVersionOpensTheNewFileAndANewVersionTakesItBack() throws {
        var rows = try JSONDecoder().decode([LocalTransfer].self, from: fixture("1.0.2"))
        let marks: [HoldRule.Told?] = [.nothing, .sent, .reachedNetwork, .unverified, .replaceable, nil]
        for index in rows.indices {
            rows[index].told = marks[index % marks.count]
            rows[index].slot = SignedSlot(sender: "account", evmNonce: 1, tonSequence: 2, expires: 3)
        }
        let old = try JSONDecoder().decode([Record102].self, from: JSONEncoder().encode(rows))
        XCTAssertEqual(old.map(\.item), rows.map(\.item))
        XCTAssertEqual(old.map(\.mortality?.nonce), rows.map(\.mortality?.nonce))
        XCTAssertEqual(old.map(\.bitcoinInputs?.first?.txid), rows.map(\.bitcoinInputs?.first?.txid))
        XCTAssertEqual(old.map(\.bitcoinBroadcast), rows.map(\.bitcoinBroadcast))
        // The old version drops the marks it does not know. Then the unsettled payments hold again.
        let back = try JSONDecoder().decode([LocalTransfer].self, from: JSONEncoder().encode(old))
        XCTAssertEqual(back.map(\.item), rows.map(\.item))
        XCTAssertTrue(back.allSatisfy { $0.told == nil && $0.slot == nil })
    }

    /// Networks that answer, but know nothing about any of the payments.
    private func installSilentNetworks(solanaHeight: Int = 100) {
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url), missing = EngineStubURLProtocol.Response(status: 404, body: ["error": "not found"])
            guard request.httpMethod == "POST" else {
                if url.path.contains("/outspend/") { return ["spent": false] }
                return missing
            }
            guard let body = try? EngineStubURLProtocol.body(request), let method = body["method"] as? String else { return missing }
            let result: Any
            switch method {
            case "eth_chainId": result = "0x1"
            case "eth_getTransactionByHash", "eth_getTransactionReceipt": result = NSNull()
            case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
            case "getEpochInfo": result = ["blockHeight": solanaHeight, "absoluteSlot": solanaHeight + 1]
            case "getFirstAvailableBlock": result = 1
            case "getSignatureStatuses": result = ["context": ["slot": solanaHeight + 2], "value": [NSNull()]] as [String: Any]
            default: return missing
            }
            return ["id": 1, "jsonrpc": "2.0", "result": result] as [String: Any]
        }
    }

    private struct Hold {
        let chain: ChainID
        let version: String
        /// The longest that the newest record holds without any answer.
        let limit: TimeInterval
        let hashes: Int
        var reason = Stop.Reason.unverified
    }

    private static let polkadotAssetHub = ChainID("68d56f15f85d3136970ec16946040bc1752654e906147f7e43e9d539d7c3de2f")
    private static let holds = [
        Hold(chain: "eip155:1", version: "1.0.1", limit: 3600, hashes: 2),
        Hold(chain: .solanaMainnet, version: "1.0.1", limit: 3600, hashes: 1),
        Hold(chain: .solanaMainnet, version: "1.0.2", limit: 3600, hashes: 2),
        Hold(chain: polkadotAssetHub, version: "1.0.1", limit: 3600, hashes: 1),
        Hold(chain: Catalog.bitcoinID, version: "1.0.2", limit: 600, hashes: 2, reason: .replaceable),
        Hold(chain: TonNetwork.mainnet.chainID, version: "1.0.2", limit: 361, hashes: 1),
        Hold(chain: IrohaConnectNetwork.taira.chainID, version: "1.0.2", limit: 121, hashes: 1)
    ]

    /// Every hold of a released record ends in one stop, whether its wallet is still there or not.
    func testEveryReleasedHoldEndsInOneStop() async throws {
        installSilentNetworks()
        let store = open().0
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "First", source: .mnemonic(words: words, options: .standard))
        for hold in Self.holds {
            for isKnown in [true, false] {
                let signer = isKnown ? wallet.id : WalletID()
                // Rows with a recorded era are settled by a node: see RepeatedSubstratePaymentTests.
                let rows = try JSONDecoder().decode([LocalTransfer].self, from: fixture(hold.version, wallet: signer)).filter { $0.mortality == nil }
                try JSONEncoder().encode(rows).write(to: directory.appendingPathComponent("activity.json"))
                let (store, network) = open()
                try await store.unlock(.password(password))
                let account = try await network.transferAccount(wallet.id, on: hold.chain)
                let newest = try XCTUnwrap(rows.filter { $0.item.assetID.chainID == hold.chain && $0.item.status == .pending }.map(\.item.timestamp).max())
                func stop() async throws -> Stop? {
                    do { _ = try await network.settleEarlier(on: hold.chain, sender: account); return nil }
                    catch {
                        guard let stop = Stop(error) else { throw error }
                        return stop
                    }
                }
                clock.mutate { $0 = newest.addingTimeInterval(hold.limit - 1) }
                let early = try await stop()
                XCTAssertTrue([.mayStillLand, .notChecked].contains(early?.reasons.last), "\(hold) \(String(describing: early?.reasons))")
                clock.mutate { $0 = newest.addingTimeInterval(hold.limit) }
                let last = try await stop()
                XCTAssertEqual(last?.hashes.count, hold.hashes, "\(hold)")
                XCTAssertEqual(Set(last?.reasons ?? []), [hold.reason], "\(hold)")
                await network.userSaw(try XCTUnwrap(last))
                let next = try await stop()
                XCTAssertNil(next, "\(hold)")
            }
        }
    }

    /// Both hosts are past the last block for one payment, and its history is complete. The other one has no such block on record.
    func testAReleasedSolanaRecordWithItsValidityIsSettledByProof() async throws {
        installSilentNetworks(solanaHeight: 251)
        var (store, network) = open()
        try await store.initialize(password: password)
        let wallet = try await store.addWallet(name: "First", source: .mnemonic(words: words, options: .standard))
        try fixture("1.0.2", wallet: wallet.id).write(to: directory.appendingPathComponent("activity.json"))
        (store, network) = open()
        try await store.unlock(.password(password))
        clock.mutate { $0 = start.addingTimeInterval(3700) }
        let account = try await network.transferAccount(wallet.id, on: .solanaMainnet)
        do { _ = try await network.settleEarlier(on: .solanaMainnet, sender: account); XCTFail("The other record was not told") }
        catch { XCTAssertEqual(Stop(error)?.hashes, ["sigwithoutvalidity"]) }
        let failed = try await store.localActivity(wallet.id).filter { $0.status == .failed }.compactMap(\.hash)
        XCTAssertTrue(failed.contains("sigwithvalidity"))
    }
}
