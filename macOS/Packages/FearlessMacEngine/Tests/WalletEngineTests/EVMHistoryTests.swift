import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

private final class HistoryRequestObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let url = task.originalRequest?.url else { return }
        lock.withLock { urls.append(url) }
    }

    func sawRequest(to endpoint: URL) -> Bool {
        lock.withLock {
            urls.contains { $0.host == endpoint.host && $0.pathComponents.starts(with: endpoint.pathComponents) }
        }
    }
}

final class EVMHistoryTests: XCTestCase {
    private let account = "0x1111111111111111111111111111111111111111"
    private let recipient = "0xabcdefabcdefabcdefabcdefabcdefabcdefabcd"
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func services(live: Bool = false, observer: HistoryRequestObserver? = nil) -> WalletServices {
        var configuration = WalletEngineConfiguration.default
        configuration.storageDirectory = directory
        configuration.keychainService = directory.lastPathComponent
        if let observer {
            configuration.urlSession = URLSession(configuration: configuration.urlSession.configuration,
                                                  delegate: observer, delegateQueue: nil)
        } else if !live {
            let session = URLSessionConfiguration.ephemeral
            session.protocolClasses = [EngineStubURLProtocol.self]
            configuration.urlSession = URLSession(configuration: session)
        }
        return WalletEngineFactory.makeLiveServices(configuration: configuration)
    }

    func testBlockscoutActivityPaginatesNativeAndTokenTransfersAtTheSameTimestamp() async throws {
        let from = ["hash": account], to = ["hash": recipient.uppercased()]
        let timestamp = "2026-11-20T12:34:56.000000Z"
        let contract = "0xdac17f958d2ee523a2206206994597c13d831ec7"
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "eth.blockscout.com")
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, self.account)
            if url.query?.contains("block_number=") == true {
                XCTAssertTrue(url.query?.contains("block_number=1234") == true)
            }
            switch url.lastPathComponent {
            case "transactions":
                let mined: [String: Any] = [
                    "hash": "0xnative", "value": "789", "timestamp": timestamp, "status": "error",
                    "from": from, "to": to, "block_number": 1234, "position": 5, "fee": ["value": "42"]
                ]
                return ["items": [["hash": "0xpending", "value": "5"], mined]]
            case "token-transfers":
                XCTAssertTrue(url.query?.contains("type=ERC-20") == true)
                XCTAssertTrue(url.query?.contains("token=" + contract) == true)
                return ["items": [[
                    "transaction_hash": "0xtoken", "timestamp": timestamp, "from": to, "to": from,
                    "block_number": 1234, "log_index": 50, "token": ["address_hash": contract], "total": ["value": "321"]
                ]]]
            default: throw URLError(.unsupportedURL)
            }
        }

        let services = services()
        let chain = ChainID("eip155:1")
        let wallet = try await services.wallets.addWallet(name: "Public", source: .watchOnly(substrateAddress: nil, evmAddress: account))
        let catalogAssets = await services.catalog.assets()
        let usdt = try XCTUnwrap(catalogAssets.first { $0.chainID == chain && $0.symbol == "USDT" })
        let assets = [AssetID.native(chain), usdt.id]
        let first = try await services.activity.activity(of: wallet.id, assets: assets, before: nil, limit: 1)
        XCTAssertTrue(first.unavailable.isEmpty)
        XCTAssertEqual(first.items.map(\.hash), ["0xtoken"])
        XCTAssertEqual(first.items.first?.amount, TokenAmount(units: "321", decimals: 6))
        XCTAssertEqual(first.items.first?.direction, .incoming)
        let second = try await services.activity.activity(of: wallet.id, assets: assets, before: XCTUnwrap(first.nextCursor), limit: 1)
        XCTAssertTrue(second.unavailable.isEmpty)
        XCTAssertEqual(second.items.map(\.hash), ["0xnative"])
        XCTAssertEqual(second.items.first?.amount, TokenAmount(units: "789", decimals: 18))
        XCTAssertEqual(second.items.first?.fee?.units, "42")
        XCTAssertEqual(second.items.first?.direction, .outgoing)
        XCTAssertEqual(second.items.first?.status, .failed)
        XCTAssertNil(second.nextCursor)

        EngineStubURLProtocol.install { request in
            XCTAssertEqual(request.url?.lastPathComponent, "transactions")
            return ["items": []] as [String: [String]]
        }
        let nativeOnly = try await services.activity.activity(of: wallet.id, assets: [.native(chain)])
        XCTAssertTrue(nativeOnly.unavailable.isEmpty)
    }

    func testLedgerActivityReadsEntireBoundaryBlockBeforeReturningAPage() async throws {
        func transaction(_ hash: String, block: Int, time: String, amount: String) -> [String: Any] {
            [
                "hash": hash, "from": account, "to": recipient, "value": amount,
                "gas_used": "21", "gas_price": "5", "status": 1,
                "block": ["height": block, "time": time]
            ]
        }
        let newer = "2026-11-20T12:34:56Z", older = "2026-11-20T12:34:55Z"
        let firstBlock = [
            transaction("0x1", block: 12, time: newer, amount: "10"),
            transaction("0x2", block: 12, time: newer, amount: "20")
        ]
        let secondBlock = [
            transaction("0x3", block: 12, time: newer, amount: "30"),
            transaction("0x4", block: 11, time: older, amount: "40")
        ]
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "explorers.api.live.ledger.com")
            XCTAssertEqual(url.path, "/blockchain/v4/bnb/address/\(self.account)/txs")
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(query.first { $0.name == "order" }?.value, "descending")
            if let upper = query.first(where: { $0.name == "to_height" })?.value {
                XCTAssertEqual(upper, "12")
            }
            if query.contains(where: { $0.name == "token" && $0.value == "next+token" }) {
                XCTAssertTrue(url.absoluteString.contains("token=next%2Btoken"))
                return ["data": secondBlock]
            }
            return ["data": firstBlock, "token": "next+token"]
        }
        let services = services()
        let asset = AssetID.native(ChainID("eip155:56"))
        let wallet = try await services.wallets.addWallet(name: "Public", source: .watchOnly(substrateAddress: nil, evmAddress: account))
        let first = try await services.activity.activity(of: wallet.id, assets: [asset], before: nil, limit: 1)
        XCTAssertTrue(first.unavailable.isEmpty)
        XCTAssertEqual(first.items.map(\.hash), ["0x3"])
        XCTAssertEqual(first.items.first?.fee?.units, "105")
        let second = try await services.activity.activity(of: wallet.id, assets: [asset], before: XCTUnwrap(first.nextCursor), limit: 3)
        XCTAssertTrue(second.unavailable.isEmpty)
        XCTAssertEqual(Set(second.items.compactMap(\.hash)), ["0x1", "0x2", "0x4"])
        XCTAssertNil(second.nextCursor)
    }

    func testLiveEVMActivityReturnsKnownPublicTransferHistory() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        let live = services(live: true)
        let samples = [
            ("eip155:1", "0x1e459ceb323152f1f5d6a7639f46e287ce8423b3"),
            ("eip155:56", "0x46e5274a8be91252544895350788e40bd9977d69"),
            ("eip155:137", "0xd8cd194d5d9b6548e705c3bc89bba3f9ca7e34f6"),
            ("eip155:11155111", "0xc1f5223df4c74df7ebf9539533a90ce5a7a07fd0")
        ]
        for (chain, address) in samples {
            let wallet = try await live.wallets.addWallet(name: chain, source: .watchOnly(substrateAddress: nil, evmAddress: address))
            let page = try await live.activity.activity(of: wallet.id, assets: [.native(ChainID(chain))], before: nil, limit: 20)
            XCTAssertTrue(page.unavailable.isEmpty, "\(chain): \(page.unavailable)")
            XCTAssertTrue(page.localOnly.isEmpty, chain)
            XCTAssertFalse(page.items.isEmpty, "\(chain): public account has transfer history")
            print("Live Activity \(chain): \(page.items.count) transfers.")
            if let cursor = page.nextCursor {
                let older = try await live.activity.activity(of: wallet.id, assets: [.native(ChainID(chain))], before: cursor, limit: 20)
                XCTAssertTrue(older.unavailable.isEmpty, "\(chain): \(older.unavailable)")
                XCTAssertTrue(Set(page.items.map(\.id)).isDisjoint(with: older.items.map(\.id)), chain)
            }
        }
    }

    func testLiveActivityCanRefreshAllBundledNetworksTogether() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1")
        let observer = HistoryRequestObserver()
        let live = services(live: true, observer: observer)
        let address = "cnRm35c1p1rzHxchmXV3QnCcyxdRLDqVqkomgYYwqmQSWP1pQ"
        let peer = "cnVRpXiJtnyJwwpK1XUjVdCPjEiT7ZS37P13VG5ko1CmjtfY3"
        // Use a quiet EVM address so unrelated EVM traffic doesn't displace the historical XOR witnesses.
        // This is the last 20 bytes of SHA-256("Fearless macOS ten-network Activity read-only fixture").
        let wallet = try await live.wallets.addWallet(name: "Public accounts", source: .watchOnly(
            substrateAddress: address, evmAddress: "0x9c23a157ce630cc1bfb1110626ed0c2b6d9656c5"
        ))
        let page = try await live.activity.activity(of: wallet.id, assets: nil)
        XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
        XCTAssertTrue(page.localOnly.isEmpty, "\(page.localOnly)")

        let expectedNetworks: Set<String> = ["SORA 2", "Polkadot", "Polkadot Asset Hub", "Kusama", "Kusama Asset Hub",
                                             "Westend", "Ethereum", "BNB Smart Chain", "Polygon", "Sepolia"]
        // Only the Substrate and EVM accounts were imported into this watch-only wallet.
        XCTAssertEqual(wallet.ecosystems, [.substrate, .evm])
        let queriedNetworks = try Catalog.networks.filter { network in
            guard wallet.ecosystems.contains(network.ecosystem) else { return false }
            let url = try XCTUnwrap(network.history.flatMap { URL(string: $0.url) }, network.name)
            return observer.sawRequest(to: url)
        }.map(\.name)
        XCTAssertEqual(Set(queriedNetworks), expectedNetworks)
        print("Live Activity queried \(queriedNetworks.count) networks together: \(queriedNetworks.joined(separator: ", ")).")

        let sora = try XCTUnwrap(Catalog.networks.first { $0.name == "SORA 2" })
        let witnesses: [(String, ActivityDirection, String, TimeInterval)] = [
            ("0x6dde2d4bb09cf297a550cb9a14ab4fef3da78b1085c4a5bc70959a24c1606c15", .outgoing, "1000000000000000000", 1795977492),
            ("0x1357fb314d2b2b32a4879d0c38dad246259d5711ec045eda007464627a5dea8c", .incoming, "3000000000000000000", 1774299918)
        ]
        for (hash, direction, units, timestamp) in witnesses {
            let matches = page.items.filter { $0.assetID == .native(sora.id) && $0.hash == hash }
            XCTAssertEqual(matches.count, 1, hash)
            let item = try XCTUnwrap(matches.first)
            XCTAssertEqual(item.direction, direction)
            XCTAssertEqual(item.counterparty, peer)
            XCTAssertEqual(item.amount, TokenAmount(units: units, decimals: 18))
            XCTAssertEqual(item.status, .success)
            XCTAssertEqual(item.timestamp.timeIntervalSince1970, timestamp, accuracy: 1)
            print("SORA 2 \(item.direction.rawValue): \(item.amount.units) XOR base units, hash \(hash).")
        }
    }
}
