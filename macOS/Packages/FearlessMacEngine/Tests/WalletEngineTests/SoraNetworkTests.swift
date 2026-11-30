import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SoraNetworkTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let xor = AssetID.native(.soraMainnet)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testReceiveExistingSubstrateAccountOnSora() async throws {
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: .shared))
        let dotAddress = "15oF4uVJwmo4TdGW7VfQxNLavjCXviqxT9S1MgbjMNHr6Sp5"
        let soraAddress = "cnWHXYTKQwMV96ZuTKbqTA23FuPcmWjrDyLNzCXYL92G9tmtm"
        // WalletCore at de902a120 (Mac 1.0.0) encoded this public, pre-SORA watch-only wallet.
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "sora-upgrade-wallets", withExtension: "json"))
        let legacy = try Data(contentsOf: fixture)
        let files = EngineFiles(directory: directory)
        try files.write(legacy, to: "wallets.json")
        let wallets = try await store.wallets()
        let alice = try XCTUnwrap(wallets.first)
        let dot = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot" })
        let originalAddress = try await store.address(of: alice.id, on: dot.id)
        XCTAssertEqual(originalAddress, dotAddress)
        let receive = try await store.address(of: alice.id, on: .soraMainnet)
        XCTAssertEqual(receive, soraAddress)
        XCTAssertEqual(try files.contents(of: "wallets.json"), legacy)
        let network = NetworkServices(store: store, session: .shared)
        let validated = await network.validateRecipient(receive, on: .soraMainnet)
        XCTAssertEqual(validated, .valid(normalized: soraAddress))
        let wrongNetwork = await network.validateRecipient(dotAddress, on: .soraMainnet)
        guard case .wrongNetwork = wrongNetwork else { return XCTFail("Accepted a Polkadot-formatted recipient") }
    }

    func testMainnetBalanceMatchesSoraRuntimeAPI() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1", "Read-only mainnet check")
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: .shared))
        let network = NetworkServices(store: store, session: .shared)
        let address = "cnVZupdKqs39gQYXKSbXaGfYEATPwFwcRAhAq6ZrbhYLndSZY"
        let wallet = try await store.addWallet(name: "Public account", source: .watchOnly(substrateAddress: address, evmAddress: nil))
        let balances = await network.balances(of: wallet.id, assets: [xor])
        let displayed = try XCTUnwrap(balances[xor]).get()
        XCTAssertEqual(displayed.total.decimals, 18)
        let block = try await network.blockHash(.soraMainnet)
        let funds = try await network.funds(xor, address: address, at: block)
        let xorID = "0x02" + String(repeating: "00", count: 31)
        let expected = try await network.rpc(.soraMainnet, "assets_totalBalance", [address, xorID, block])
        XCTAssertEqual(String(funds.total), (expected as? [String: String])?["balance"])
        print("SORA 2 finalized block \(block), total XOR base units \(funds.total)")
    }

    // Requires a local SORA mainnet fork with signature verification and dev_setStorage.
    // The literal loopback endpoint is selected and verified before any wallet is funded.
    func testSignedTransferOnLocalSoraFork() async throws {
        let port = ProcessInfo.processInfo.environment["FEARLESS_SORA_FORK_PORT"].flatMap(UInt16.init)
        try XCTSkipIf(port == nil, "Set FEARLESS_SORA_FORK_PORT to the local fork’s TLS port")
        let url = try XCTUnwrap(URL(string: "wss://127.0.0.1:\(try XCTUnwrap(port))"))
        let session = CovM3LoopbackTrust.session()
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: UUID().uuidString, urlSession: session))
        let network = NetworkServices(store: store, session: session)
        let password = "Local-Fork-Only-Password2026"
        try await store.initialize(password: password)
        let node = try await network.addCustomNode(name: "Local SORA fork", url: url, for: .soraMainnet)
        await network.selectNode(node, for: .soraMainnet)
        let pinned = await network.selectedNode(for: .soraMainnet)
        guard pinned?.url == url else { return XCTFail("Local fork selection failed") }

        func newWallet(_ name: String) async throws -> Wallet {
            let words = try await store.generateMnemonic(length: .words12)
            return try await store.addWallet(name: name, source: .created(words: words, options: .standard))
        }
        func balance(_ wallet: Wallet) async throws -> TokenAmount {
            let result = await network.balances(of: wallet.id, assets: [xor])
            return try XCTUnwrap(result[xor]).get().total
        }

        let sender = try await newWallet("Sender")
        let recipient = try await newWallet("Recipient")
        let from = try await store.address(of: sender.id, on: .soraMainnet)
        let to = try await store.address(of: recipient.id, on: .soraMainnet)
        let starting = try XCTUnwrap(TokenAmount(units: "100000000000000000000", decimals: 18))
        let account: [String: Any] = ["providers": 1, "data": ["free": starting.units]]
        _ = try await network.rpc(.soraMainnet, "dev_setStorage", [["System": ["Account": [[[from], account]]]]])
        let before = try await balance(sender)
        let initialRecipient = try await balance(recipient)
        XCTAssertEqual(before, starting)
        XCTAssertTrue(initialRecipient.isZero)
        let request = try TransferRequest(walletID: sender.id, assetID: xor, recipient: to,
                                          amount: XCTUnwrap(TokenAmount(units: "1234567890123456789", decimals: 18)))
        let review = await network.prepare(request)
        guard review.canSubmit, let fee = review.fee else { return XCTFail("Fork fee review failed: \(review.issues)") }
        XCTAssertEqual(fee.assetID, xor)
        XCTAssertFalse(fee.amount.isZero)
        var stages = [TransferProgress]()
        for try await stage in try await network.submit(request, approval: .password(password)) {
            stages.append(stage)
        }
        XCTAssertEqual(stages.last, .finalized, "\(stages)")
        let received = try await balance(recipient)
        let remaining = try await balance(sender)
        XCTAssertEqual(received, request.amount)
        XCTAssertEqual(remaining, starting.subtracting(request.amount)?.subtracting(fee.amount))
        print("SORA 2 local fork: \(stages), recipient credited \(received.units), fee \(fee.amount.units), sender balance \(remaining.units)")
    }
}
