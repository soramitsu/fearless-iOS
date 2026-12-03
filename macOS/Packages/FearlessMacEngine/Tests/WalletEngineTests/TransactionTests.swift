import BigInt
import Foundation
import SSFModels
import SSFUtils
import WalletCore
import XCTest
@testable import WalletEngine

final class TransactionTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: ext)))
    }

    func testAssetHubMetadataStorageAndSignedExtrinsicAgainstPolkadotJS() throws {
        struct Recording: Decodable {
            struct Entry: Decodable { let key, value: String }
            let specVersion, transactionVersion: UInt32
            let system, assets: Entry
        }
        let recording = try JSONDecoder().decode(Recording.self, from: fixture("storage", "json"))
        let metadata = try (fixture("asset-hub.scale", "deflate") as NSData).decompressed(using: .zlib) as Data
        let rt = try SubstrateRuntime(
            data: metadata,
            spec: recording.specVersion,
            transaction: recording.transactionVersion
        )
        let system = try Data(hexStringSSF: recording.system.key)
        let spec = try rt.storage("System", "Account", keys: [system.suffix(32)])
        XCTAssertEqual(spec.key, recording.system.key)
        let account = try rt.decode(Data(hexStringSSF: recording.system.value), type: spec.type)
        let funds = try Funds.system(account, minimum: rt.existentialDeposit)
        XCTAssertEqual(funds.total, 10_041_752_589)
        XCTAssertEqual(funds.transferable, funds.total)
        let asset = try Data(hexStringSSF: recording.assets.key)
        let path = try rt.storage(
            "Assets",
            "Account",
            keys: [Data(asset.dropFirst(48).prefix(4)), Data(asset.suffix(32))]
        )
        XCTAssertEqual(path.key, recording.assets.key)
        let holder = try rt.decode(Data(hexStringSSF: recording.assets.value), type: path.type)
        XCTAssertEqual(try SubstrateRuntime.number(holder["balance"]), 1_000_000_000_000)
        let liquid = try Funds.asset(
            holder,
            details: .dictionaryValue([
                "min_balance": .stringValue("10"),
                "supply": .stringValue("1000000000000"),
                "status": .arrayValue([.stringValue("Live"), .null])
            ]),
            frozen: nil,
            held: nil
        )
        XCTAssertEqual(liquid.transferable, liquid.total)
        let vector = try JSONDecoder().decode([String: String].self, from: fixture("extrinsic", "json"))
        let id = try ChainID(String(XCTUnwrap(vector["genesis"]).dropFirst(2)))
        let sender = try Data(hexStringSSF: XCTUnwrap(vector["sender"]))
        let dest = Data(repeating: 2, count: 32)
        let block = try XCTUnwrap(vector["block"])
        let context = SubstrateRuntime.SigningContext(sender: sender, nonce: 7, height: 1234, block: block)
        let builder = try rt.builder(
            dest: dest,
            asset: .native(id),
            amount: 12345,
            keepAlive: true,
            context: context
        )
        XCTAssertEqual(try rt.payload(builder).toHex(), vector["payload"])
        let encoded = try rt.encode(
            builder,
            crypto: .ed25519,
            signature: Data(hexStringSSF: XCTUnwrap(vector["signature"]))
        )
        XCTAssertEqual(encoded.toHex(includePrefix: true), vector["encoded"])
        let token = try rt.builder(
            dest: dest,
            asset: AssetID(chainID: id, key: "asset:1984"),
            amount: 12345,
            keepAlive: true,
            context: context
        )
        let tokenPayload = try rt.payload(token)
        XCTAssertTrue(tokenPayload.toHex().hasPrefix("3209" + "011f00" + dest.toHex() + "e5c0"))
    }

    func testSoraXorSignedExtrinsicMatchesPolkadotJS() throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.genesis == ChainID.soraMainnet.rawValue })
        let rt = try SubstrateRuntime(
            data: snapshot.bytes(for: snapshot.codeHash),
            spec: snapshot.specVersion, transaction: snapshot.transactionVersion
        )
        // @polkadot/api Assets.transfer on SORA spec 142/tx 134, Ed25519 test seed 0x05 x 32.
        let sender = try Data(hexStringSSF: "6e7a1cdd29b0b78fd13af4c5598feff4ef2a97166e3ca6f2e4fbfccd80505bf1")
        let recipient = Data(repeating: 2, count: 32)
        let block = Data(repeating: 3, count: 32)
        let context = SubstrateRuntime.SigningContext(
            sender: sender, nonce: 7, height: 1234, block: block.toHex(includePrefix: true)
        )
        let amount: BigUInt = 1_000_000_000_000_000_001
        let xor = AssetID.native(.soraMainnet)
        let builder = try rt.builder(dest: recipient, asset: xor, amount: amount, keepAlive: false, context: context)
        let call = "150102" + String(repeating: "00", count: 31) + recipient.toHex() + "010064a7b3b6e00d0000000000000000"
        let extra = "25011c00"
        let payload = try rt.payload(builder)
        XCTAssertEqual(payload.toHex(), call + extra + "8e00000086000000" + snapshot.genesis + block.toHex())
        let key = try WalletKeys.importSource(.seed(
            hex: String(repeating: "05", count: 32), ecosystem: .substrate,
            options: .init(substrateCryptoType: .ed25519)
        ))
        let signature = try XCTUnwrap(key.secret).sign(payload, ecosystem: .substrate)
        let reference = "5d17242cb055d9968810fb5c5b3b88a1048613cafb451eabe1f1807e45e9552a" +
            "737ea8f421ed3e8369508d063ffa9e4240d81de41f5598b62c2f5f59bddb100f"
        XCTAssertEqual(signature.toHex(), reference)
        let transaction = try rt.encode(builder, crypto: .ed25519, signature: signature)
        XCTAssertEqual(transaction.toHex(), "e10284" + sender.toHex() + "00" + reference + extra + call)
        for (crypto, discriminator, length, prefix): (WalletCore.CryptoType, String, Int, String) in [
            (.sr25519, "01", 64, "e10284"), (.ecdsa, "02", 65, "e50284")
        ] {
            let stub = Data(repeating: 1, count: length)
            let encoded = try rt.encode(builder, crypto: crypto, signature: stub)
            XCTAssertEqual(encoded.toHex(), prefix + sender.toHex() + discriminator + stub.toHex() + extra + call)
        }
        XCTAssertThrowsError(try rt.builder(dest: recipient, asset: xor, amount: amount, keepAlive: true, context: context))
        XCTAssertThrowsError(try rt.builder(
            dest: recipient, asset: xor, amount: BigUInt(1) << 128, keepAlive: false, context: context
        ))
        XCTAssertThrowsError(try rt.builder(
            dest: recipient, asset: .init(chainID: .soraMainnet, key: "asset:1337"),
            amount: amount, keepAlive: false, context: context
        ))
    }

    func testSoraRejectsUnreviewedFeeExtension() throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.genesis == ChainID.soraMainnet.rawValue })
        var bytes = try snapshot.bytes(for: snapshot.codeHash)
        let path = ScaleEncoder()
        try ["xor_fee", "extension", "ChargeTransactionPayment"].encode(scaleEncoder: path)
        let range = try XCTUnwrap(bytes.range(of: path.encode()))
        let changed = ScaleEncoder()
        try ["new_fee", "extension", "ChargeTransactionPayment"].encode(scaleEncoder: changed)
        bytes.replaceSubrange(range, with: changed.encode())
        let rt = try SubstrateRuntime(data: bytes, spec: snapshot.specVersion, transaction: snapshot.transactionVersion)
        let account = Data(repeating: 2, count: 32)
        XCTAssertThrowsError(try rt.builder(
            dest: account, asset: .native(.soraMainnet), amount: 7, keepAlive: false,
            context: .init(sender: account, nonce: 0, height: 0, block: "0x" + snapshot.genesis)
        )) {
            XCTAssertEqual($0 as? WalletError, .transferRejected("Unsupported SORA 2 fee extension."))
        }
    }

    func testLiveSoraXorFeeAndFinalizedDispatch() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1",
                          "Read-only public RPC smoke is opt-in.")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var config = WalletEngineConfiguration.default
        config.storageDirectory = directory
        config.keychainService = UUID().uuidString
        let store = EngineStore(configuration: config)
        let rpc = NetworkServices(store: store, session: config.urlSession)
        let alice = "cnWHXYTKQwMV96ZuTKbqTA23FuPcmWjrDyLNzCXYL92G9tmtm"
        let wallet = try await store.addWallet(
            name: "Public Alice", source: .watchOnly(substrateAddress: alice, evmAddress: nil)
        )
        let chain = ChainID.soraMainnet
        let asset = AssetID.native(chain)
        let recipientAccount = WalletAccount(
            ecosystem: .substrate, cryptoType: .sr25519, publicKey: Data(repeating: 2, count: 32), derivationPath: nil
        )
        let recipient = try WalletKeys.address(recipientAccount, prefix: 69)
        let quote = await rpc.prepare(.init(
            walletID: wallet.id, assetID: asset, recipient: recipient,
            amount: try XCTUnwrap(TokenAmount(units: "1", decimals: 18))
        ))
        let fee = try XCTUnwrap(quote.fee, "SORA 2 fee issues: \(quote.issues)")
        XCTAssertEqual(fee.assetID, asset)
        XCTAssertGreaterThan(try XCTUnwrap(BigUInt(fee.amount.units)), 0)
        XCTAssertTrue(quote.issues.contains(.watchOnlyWallet))
        let block = try await rpc.blockHash(chain)
        let (_, calls) = try await rpc.finalizedBody(chain, block: block)
        // The timestamp inherent is required in every valid SORA block and must have succeeded.
        let hash = try Data(hexStringSSF: XCTUnwrap(calls.first)).blake2b32().toHex(includePrefix: true)
        try await rpc.confirmDispatch(chain, block: block, hash: hash)
        print("Read-only SORA 2 XOR fee \(fee.amount.units) base units, confirmed finalized dispatch in \(block).")
    }

    func testFrozenBalanceDiscountsReservedAndRespectsProviderReference() throws {
        let record = SSFUtils.JSON.dictionaryValue(["consumers": .stringValue("1"), "providers": .stringValue("1"),
                                                    "data": .dictionaryValue([
                                                        "free": .stringValue("120"),
                                                        "reserved": .stringValue("50"),
                                                        "frozen": .stringValue("70")
                                                    ])])
        let funds = try Funds.system(record, minimum: 30)
        XCTAssertEqual(funds.total, 170)
        XCTAssertEqual(funds.transferable, 90)
        XCTAssertEqual(try Funds.system(record, minimum: 5).transferable, 100)
    }

    func testLegacyAndTypedTransactionSignatures() throws {
        struct Case: Decodable {
            let type: Int
            let key, to, unsigned, signed: String
        }
        for vector in try JSONDecoder().decode([Case].self, from: fixture("evm-signatures", "json")) {
            let source = try WalletKeys.importSource(.seed(hex: vector.key, ecosystem: .evm, options: .standard))
            let typed = vector.type == 2
            let tx = try EVMTransfer(
                chain: 1,
                nonce: typed ? 0 : 9,
                gas: 21000,
                feeCap: typed ? 21_000_000_000 : 20_000_000_000,
                priority: typed ? 1_000_000_000 : nil,
                to: Data(hexStringSSF: vector.to),
                value: BigUInt(1_000_000_000_000_000_000),
                input: Data()
            )
            let unsigned = try tx.encode()
            XCTAssertEqual(unsigned.toHex(includePrefix: true), vector.unsigned)
            let signature = try XCTUnwrap(source.secret).sign(unsigned, ecosystem: .evm)
            XCTAssertEqual(try tx.encode(signature: signature).toHex(includePrefix: true), vector.signed)
        }
    }
}
