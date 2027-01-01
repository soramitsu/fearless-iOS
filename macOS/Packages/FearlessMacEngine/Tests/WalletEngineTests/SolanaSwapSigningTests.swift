import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaSwapSigningTests: XCTestCase {
    /// A swap is followed for a moment after its test ended. The next test's node must not get those questions.
    override func tearDown() async throws { try await Task.sleep(for: .milliseconds(300)) }

    private func fixture(_ name: String) throws -> [String: Any] {
        let file = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private func install(_ fixture: [String: Any], fee: UInt64 = 5000, down: String? = nil, onSend: ((String) throws -> Any)? = nil) throws {
        let tables = try XCTUnwrap(fixture["tables"] as? [String: [String: String]])
        let accounts = try XCTUnwrap(fixture["accounts"] as? [String: Any])
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let params = body["params"] as? [Any] ?? []
            let result: Any, host = request.url?.host
            if let down, host == down { throw URLError(.cannotConnectToHost) }
            switch body["method"] as? String {
            case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
            case "getMultipleAccounts":
                let keys = try XCTUnwrap(params[0] as? [String])
                if host == "solana-rpc.publicnode.com", keys.count > 10 {
                    return EngineStubURLProtocol.Response(status: 403, body: ["jsonrpc": "2.0", "id": 1, "error": [
                        "code": -32602, "message": "A maximum of 10 accounts is allowed."
                    ] as [String: Any]] as [String: Any])
                }
                let rows: [Any] = try keys.map { key in
                    if let table = tables[key], let data = table["data"] {
                        return ["owner": try XCTUnwrap(table["owner"]), "data": [data, "base64"], "executable": false,
                                "space": try XCTUnwrap(Data(base64Encoded: data)).count] as [String: Any]
                    }
                    return try XCTUnwrap(accounts[key])
                }
                result = ["value": rows]
            case "getMinimumBalanceForRentExemption": result = 1_488_440
            case "getFeeForMessage": result = ["value": fee]
            case "isBlockhashValid": result = ["context": ["slot": 700], "value": true] as [String: Any]
            case "getLatestBlockhash":
                XCTAssertEqual((params[0] as? [String: Any])?["minContextSlot"] as? Int, 700)
                result = ["context": ["slot": 701], "value": ["blockhash": SolanaPrograms.system, "lastValidBlockHeight": 650] as [String: Any]]
            case "sendTransaction":
                let options = try XCTUnwrap(params[1] as? [String: Any])
                XCTAssertEqual(options["skipPreflight"] as? Bool, false)
                result = try XCTUnwrap(onSend)(XCTUnwrap(params[0] as? String))
            default: throw SolanaSwapError.unsupported
            }
            return ["jsonrpc": "2.0", "id": body["id"] ?? 1, "result": result]
        }
    }

    private func services(_ folder: URL) -> WalletServices {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        return WalletEngineFactory.makeLiveServices(configuration: .init(storageDirectory: folder, keychainService: folder.lastPathComponent,
                                                                         urlSession: URLSession(configuration: config)),
                                                    tracking: .impatient)
    }

    func testMainnetBuilderAndSDKTransactionsReviewSignAndBroadcastViaStub() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = services(folder), password = "Example-Test-Account-2026"
        let signer = try XCTUnwrap(app.solanaDApps)
        let seed = Data(SHA256.hash(data: Data("fearless native DEX SDK fixture 2026-11".utf8)))
        try await app.vault.initialize(password: password)
        let wallet = try await app.wallets.addWallet(name: "Public SDK fixture", source: .seed(hex: seed.map { String(format: "%02x", $0) }.joined(), ecosystem: .solana, options: .standard))
        let address = try await app.wallets.address(of: wallet.id, on: .solanaMainnet)
        let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: XCTUnwrap(wallet.account(for: .solana)).publicKey)
        for (name, venue, minimum) in [("jupiter-sol-usdc", "Jupiter", "0.711134"), ("jupiter-v2-sol-usdc", "Jupiter", "0.709781"), ("raydium-sol-usdc", "Raydium", "0.710957"),
                                       ("orca-sol-usdc", "Orca", "0.709692"), ("orca-cosigned-sol-usdc", "Orca", "0.708508")] {
            let sample = try fixture(name)
            try install(sample)
            XCTAssertEqual(sample["wallet"] as? String, address)
            let encoded = try XCTUnwrap(sample["transaction"] as? String), original = try SolanaCompiledTransaction(base64: encoded)
            let payload = SolanaDAppPayload.transaction(base64: encoded)
            let review = try await signer.prepareReview(payload, address: address)
            guard case .swap(let swap) = review else { return XCTFail("Expected a swap") }
            XCTAssertEqual(swap.venue, venue)
            XCTAssertEqual(swap.inputMint, SolanaPrograms.wrapped)
            XCTAssertEqual(swap.outputMint, "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v")
            XCTAssertEqual(swap.maximumInput, "0.01")
            XCTAssertEqual(swap.minimumOutput, minimum)
            XCTAssertEqual(swap.additionalRentLamports, 2 * 1_488_440)
            XCTAssertEqual(swap.networkFeeLamports, 5_000)
            let signed = try await signer.sign(payload, address: address, walletID: wallet.id, approval: .password(password), review: review)
            let submitted = try SolanaCompiledTransaction(base64: XCTUnwrap(signed.transaction))
            XCTAssertEqual(original.message, submitted.message)
            XCTAssertEqual(Array(original.signatures.dropFirst()), Array(submitted.signatures.dropFirst()))
            XCTAssertTrue(publicKey.isValidSignature(submitted.signatures[0], for: original.message))
            if name == "orca-cosigned-sol-usdc" {
                XCTAssertEqual(submitted.signatures.count, 2)
                let other = try Curve25519.Signing.PublicKey(rawRepresentation: XCTUnwrap(SolanaWire.decode(submitted.keys[1])))
                XCTAssertTrue(other.isValidSignature(submitted.signatures[1], for: submitted.message))
            }
            var broadcast: [String] = []
            try install(sample) { bytes in
                broadcast.append(bytes)
                let wire = try SolanaCompiledTransaction(base64: bytes)
                XCTAssertEqual(wire.message, original.message)
                return SolanaWire.base58(wire.signatures[0])
            }
            let sent = try await signer.signAndSend(payload, address: address, walletID: wallet.id, approval: .password(password), review: review, validate: {})
            XCTAssertEqual(broadcast, [sent.transaction])
            let shown = try await app.activity.activity(of: wallet.id, assets: [.native(.solanaMainnet)], before: nil, limit: 20).items
            let row = try XCTUnwrap(shown.first { $0.hash == sent.signature })
            XCTAssertEqual(row.direction, .swap)
            XCTAssertEqual(row.amount.units, "10000000")
            XCTAssertEqual(row.title, venue + " swap")
            // The page showed the hash, so the next swap may go.
            await app.transfers.acknowledge([.init(chainID: .solanaMainnet, hash: sent.signature, message: .sent)])
            try install(sample, fee: 8_000)
            do {
                _ = try await signer.sign(payload, address: address, walletID: wallet.id, approval: .password(password), review: review)
                XCTFail("Signed with a different fee")
            } catch SolanaSwapError.stale {}
        }
    }

    /// A swap names more accounts than the second node reads at once.
    func testASwapIsReviewedWhileTheFirstNodeIsDown() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["jupiter-sol-usdc", "raydium-sol-usdc", "orca-sol-usdc"] {
            let sample = try fixture(name), address = try XCTUnwrap(sample["wallet"] as? String)
            let payload = SolanaDAppPayload.transaction(base64: try XCTUnwrap(sample["transaction"] as? String))
            try install(sample)
            let usual = try await XCTUnwrap(services(folder).solanaDApps).prepareReview(payload, address: address)
            try install(sample, down: "api.mainnet-beta.solana.com")
            let backup = try await XCTUnwrap(services(folder).solanaDApps).prepareReview(payload, address: address)
            guard case .swap = backup else { return XCTFail("Expected a swap") }
            XCTAssertEqual(backup, usual, name)
        }
    }

    func testCurrentOrderWithInputPlatformFee() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = try fixture("jupiter-order-sol-usdc")
        try install(sample)
        let signer = try XCTUnwrap(services(folder).solanaDApps)
        let payload = SolanaDAppPayload.transaction(base64: try XCTUnwrap(sample["transaction"] as? String))
        let wallet = try XCTUnwrap(sample["wallet"] as? String)
        guard case let .swap(swap) = try await signer.prepareReview(payload, address: wallet) else { return XCTFail("Expected a swap") }
        XCTAssertEqual(swap.maximumInput, "0.01")
        XCTAssertEqual(swap.minimumOutput, "0.711772")
        XCTAssertEqual(swap.platformFeeBasisPoints, 2)
        XCTAssertEqual(swap.platformFeeMint, SolanaPrograms.wrapped)
    }

    func testLegacySwapAndRejectionOfUnverifiedMainnetAccounts() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let signer = try XCTUnwrap(services(folder).solanaDApps)
        let orca = try fixture("orca-sol-usdc")
        let wallet = try XCTUnwrap(orca["wallet"] as? String)
        try install(orca)
        let v0 = try SolanaCompiledTransaction(base64: XCTUnwrap(orca["transaction"] as? String))
        XCTAssertTrue(v0.lookups.isEmpty)
        let legacy = Data(v0.wire.prefix(65)) + v0.message.dropFirst().dropLast()
        guard case let .swap(review) = try await signer.prepareReview(.transaction(base64: legacy.base64EncodedString()), address: wallet)
        else { return XCTFail("Expected a legacy swap") }
        XCTAssertEqual(review.venue, "Orca")
        let ray = try fixture("raydium-sol-usdc")
        let payload = SolanaDAppPayload.transaction(base64: try XCTUnwrap(ray["transaction"] as? String))
        var changed = ray
        var tables = try XCTUnwrap(ray["tables"] as? [String: [String: String]])
        let table = try XCTUnwrap(tables.keys.first)
        tables[table]?["owner"] = SolanaPrograms.system
        changed["tables"] = tables
        try install(changed)
        do { _ = try await signer.prepareReview(payload, address: wallet); XCTFail("Trusted a substitute lookup table") }
        catch SolanaSwapError.accounts {}
        changed = ray
        var accounts = try XCTUnwrap(ray["accounts"] as? [String: Any])
        let poolVault = "6P4tvbzRY6Bh3MiWDHuLqyHywovsRwRpfskPvyeSoHsz"
        var vault = try XCTUnwrap(accounts[poolVault] as? [String: Any])
        let raw = try XCTUnwrap(vault["data"] as? [String])
        var bytes = try XCTUnwrap(Data(base64Encoded: raw[0]))
        bytes.replaceSubrange(32..<64, with: try XCTUnwrap(SolanaWire.decode(wallet)))
        vault["data"] = [bytes.base64EncodedString(), "base64"]
        accounts[poolVault] = vault
        changed["accounts"] = accounts
        try install(changed)
        do { _ = try await signer.prepareReview(payload, address: wallet); XCTFail("Trusted an unrelated writable wallet-owned account") }
        catch SolanaSwapError.accounts {}
    }

    func testSponsoredTransactionIsKnownByItsFeePayerSignatureAndKeepsTheWalletSignature() throws {
        let payer = Curve25519.Signing.PrivateKey(), wallet = Curve25519.Signing.PrivateKey()
        var message = Data([2, 0, 1, 3])
        message.append(payer.publicKey.rawRepresentation)
        message.append(wallet.publicKey.rawRepresentation)
        message.append(Data(repeating: 0, count: 32))
        message.append(Data(repeating: 17, count: 32))
        message.append(contentsOf: [1, 2, 2, 1, 0, 12, 2, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0])
        let first = try payer.signature(for: message), second = try wallet.signature(for: message)
        let partial = Data([2]) + first + Data(repeating: 0, count: 64) + message
        let tx = try SolanaCompiledTransaction(base64: partial.base64EncodedString())
        let encoded = try tx.signed(with: second, by: SolanaWire.base58(wallet.publicKey.rawRepresentation)).base64EncodedString()
        let expected = SolanaWire.base58(first)
        let complete = try NetworkServices.complete(.init(signature: SolanaWire.base58(second), transaction: encoded))
        XCTAssertEqual(SolanaWire.base58(complete.signatures[0]), expected)
        XCTAssertEqual(complete.wire.base64EncodedString(), encoded)
        XCTAssertThrowsError(try NetworkServices.complete(.init(signature: expected, transaction: partial.base64EncodedString())),
                             "Submitted a transaction lacking the wallet signature")
    }

    func testDirectRaydiumAMMV4SwapLimits() throws {
        let accounts = [SolanaPrograms.token, "pool", "authority", "base-vault", "quote-vault", "source", "destination", "wallet"]
        for op: UInt8 in [16, 17] {
            let bytes = Data([op, 10, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0])
            let swap = try SolanaSwapInstruction.decode(program: SolanaPrograms.amm, accounts: accounts, data: bytes, wallet: "wallet")
            XCTAssertEqual(swap.maximum, 10)
            XCTAssertEqual(swap.minimum, 5)
            XCTAssertEqual(swap.source, "source")
            XCTAssertEqual(swap.destination, "destination")
        }
    }

    func testRejectsTrailingJupiterDataAndUnrecognizedRoutes() throws {
        let wallet = "wallet", program = SolanaPrograms.jupiter
        let accounts = [SolanaPrograms.token, wallet, "source", "destination", program, "mint", program, "events", program, SolanaPrograms.amm]
        let swap = SolanaSwapInstruction.discriminator("route") + Data([1, 0, 0, 0, 7, 100, 0, 1])
        let amounts = Data([10, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: swap + amounts, wallet: wallet).maximum, 10)
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: swap + amounts + amounts, wallet: wallet))
        var stranded = swap
        stranded[13] = 50
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: stranded + amounts, wallet: wallet))
        var unknown = swap; unknown[12] = 255
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: unknown + amounts, wallet: wallet))
        var diverted = accounts; diverted[4] = "another recipient"
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: diverted, data: swap + amounts, wallet: wallet))
    }
}
