import CryptoKit
import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaSwapSigningTests: XCTestCase {
    private func fixture(_ name: String) throws -> [String: Any] {
        let file = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private func install(_ fixture: [String: Any], fee: UInt64 = 5000, onSend: ((String) throws -> String)? = nil) throws {
        let tables = try XCTUnwrap(fixture["tables"] as? [String: [String: String]])
        let accounts = try XCTUnwrap(fixture["accounts"] as? [String: Any])
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let params = body["params"] as? [Any] ?? []
            let result: Any
            switch body["method"] as? String {
            case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
            case "getMultipleAccounts":
                let keys = try XCTUnwrap(params[0] as? [String])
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
                                                                         urlSession: URLSession(configuration: config)))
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
            try install(sample) { bytes in
                XCTAssertEqual(bytes, signed.transaction)
                return SolanaWire.base58(submitted.signatures[0])
            }
            let txid = try await signer.broadcast(signed)
            XCTAssertEqual(txid, signed.signature)
            try install(sample, fee: 8_000)
            do {
                _ = try await signer.sign(payload, address: address, walletID: wallet.id, approval: .password(password), review: review)
                XCTFail("Signed with a different fee")
            } catch SolanaSwapError.stale {}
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

    func testRejectsTrailingJupiterDataAndUnrecognizedRoutes() throws {
        let wallet = "wallet", program = SolanaPrograms.jupiter
        let accounts = [SolanaPrograms.token, wallet, "source", "destination", program, "mint", program, "events", program, SolanaPrograms.amm]
        let swap = SolanaSwapInstruction.discriminator("route") + Data([1, 0, 0, 0, 7, 100, 0, 1])
        let amounts = Data([10, 0, 0, 0, 0, 0, 0, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: swap + amounts, wallet: wallet).maximum, 10)
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: swap + amounts + amounts, wallet: wallet))
        var unknown = swap; unknown[12] = 255
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: accounts, data: unknown + amounts, wallet: wallet))
        var diverted = accounts; diverted[4] = "another recipient"
        XCTAssertThrowsError(try SolanaSwapInstruction.decode(program: program, accounts: diverted, data: swap + amounts, wallet: wallet))
    }
}
