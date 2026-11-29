import CryptoKit
import Foundation
import IrohaCrypto
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaCustodyTests: XCTestCase {
    private let words = Array(repeating: "abandon", count: 11) + ["about"]
    private let address = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    private let recipient = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw"
    private let blockhash = "3ARMH9zfVCnU2TKiphU4xcEyWdA45fc1sjKEtYMdf3gr"

    func testSignedTransferMatchesSolanaSDK() throws {
        // solders 0.27.1 Transaction.new_signed_with_payer, using the public import12 fixture.
        let expected = "AT0Fayvq7O61M3ooxWK1LBfRxCLnO80kT1pKaC6bO/zb930qGU7uWnhSSHpjIjErqPF1x686mcvyJIRl685/ewgBAAED8DYnYkanW53jNJ7UKxXiMvZRj8IPX81PHWToH5vSWPcBAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8BAgIAAQwCAAAAFc1bBwAAAAA="
        let source = try WalletKeys.importSource(.created(words: words, options: .standard))
        let message = try SolanaWire.transferMessage(sender: address, recipient: recipient, lamports: 123_456_789, blockhash: blockhash)
        let signature = try XCTUnwrap(source.secret).sign(message, ecosystem: .solana)
        let signed = try SolanaWire.transaction(message: message, signature: signature)
        let sdk = try XCTUnwrap(Data(base64Encoded: expected))
        XCTAssertEqual(message, sdk.dropFirst(65))
        // macOS may randomize its Ed25519 nonce. Check the SDK signature in CryptoKit
        // and our signature with the independent IrohaCrypto verifier.
        let sdkSignature = Data(sdk.dropFirst().prefix(64))
        XCTAssertEqual(try SolanaWire.transaction(message: message, signature: sdkSignature), sdk)
        XCTAssertEqual(signed, Data([1]) + signature + message)
        let publicKey = try XCTUnwrap(SolanaWire.decode(address))
        XCTAssertTrue(try EDSignatureVerifier().verify(EDSignature(rawData: signature), forOriginalData: message,
                                                       usingPublicKey: EDPublicKey(rawData: publicKey)))
        XCTAssertEqual(SolanaWire.decode(SolanaWire.base58(signature), byteCount: 64), signature)

        var changed = message
        changed[changed.endIndex - 1] ^= 1
        XCTAssertThrowsError(try SolanaWire.transaction(message: changed, signature: signature))
        XCTAssertThrowsError(try SolanaWire.transaction(message: message, signature: Data(repeating: 0, count: 64)))
    }

    func testFeeOnlySelfTransferCompilesUniqueAccountKeys() throws {
        let draft = try SolanaWire.transferMessage(sender: address, recipient: address, lamports: 0, blockhash: blockhash)
        XCTAssertEqual(draft.prefix(4), Data([1, 0, 1, 2]))
        XCTAssertEqual(draft.count, 118)
        XCTAssertEqual(draft.suffix(18), Data([1, 1, 2, 0, 0, 12, 2] + Array(repeating: 0, count: 11)))
        XCTAssertThrowsError(try SolanaWire.transferMessage(
            sender: address,
            recipient: String(repeating: "1", count: 32),
            lamports: 1,
            blockhash: blockhash
        ))
        XCTAssertThrowsError(try SolanaWire.transferMessage(sender: address, recipient: recipient, lamports: 1, blockhash: "invalid"))
    }

    func testPublicAndRawKeyImportAndStrictAddressValidation() throws {
        let seed = Data(repeating: 1, count: 32)
        let raw = try WalletKeys.importSource(.seed(hex: String(repeating: "01", count: 32), ecosystem: .solana, options: .standard))
        let account = try XCTUnwrap(raw.accounts.first)
        XCTAssertEqual(raw.accounts.count, 1)
        XCTAssertEqual(account.ecosystem, .solana)
        let expected = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
        XCTAssertEqual(account.publicKey, expected.publicKey.rawRepresentation)
        let address = try WalletKeys.address(account, prefix: nil)
        let watch = try WalletKeys.importSource(.watchOnly(substrateAddress: nil, evmAddress: nil, solanaAddress: address))
        XCTAssertEqual(watch.accounts, [account])
        XCTAssertNil(watch.secret)
        let signature = try XCTUnwrap(raw.secret).sign(Data([1, 2]), ecosystem: .solana)
        XCTAssertTrue(expected.publicKey.isValidSignature(signature, for: Data([1, 2])))
        let chain = try XCTUnwrap(Catalog.networks.first { $0.ecosystem == .solana })
        XCTAssertEqual(WalletKeys.validate(address, on: chain), .valid(normalized: address))
        XCTAssertEqual(SolanaWire.decode(String(repeating: "1", count: 32)), Data(repeating: 0, count: 32))
        for bad in [address + "!", "1" + address, address + " ", String(repeating: "1", count: 1024)] {
            XCTAssertNil(SolanaWire.decode(bad))
            XCTAssertThrowsError(try WalletKeys.importSource(.watchOnly(substrateAddress: nil, evmAddress: nil, solanaAddress: bad)))
        }
    }

    func testSolanaPasswordUsesSubstrateThenEVMAndMatchesReimport() throws {
        let protected = "7zSmbu6gKkb6HB7UDPtHYjwCWuBHU1D4TpNZFm4sndQe"
        for options in [DerivationOptions(substrateDerivationPath: "///TREZOR", evmDerivationPath: "m///different"),
                        DerivationOptions(evmDerivationPath: DerivationOptions.defaultEVMPath + "///TREZOR")] {
            let imported = try WalletKeys.importSource(.mnemonic(words: words, options: options))
            let account = try XCTUnwrap(imported.accounts.first { $0.ecosystem == .solana })
            XCTAssertEqual(try WalletKeys.address(account, prefix: nil), protected)
            let backup = try XCTUnwrap(imported.secret).mnemonicBackup()
            let again = try WalletKeys.importSource(.mnemonic(words: backup.words, options: backup.options))
            XCTAssertEqual(imported.accounts, again.accounts)
        }
    }
}
