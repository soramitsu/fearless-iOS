import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Import paths that must refuse bad input, and wallet access without a vault.
final class CovM3WalletImportTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("covm3-\(UUID().uuidString)")
    private let password = "Published-Test-Password2026"
    private let words = Array(repeating: "abandon", count: 11) + ["about"]

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func store() -> EngineStore {
        EngineStore(configuration: .init(storageDirectory: directory, keychainService: "covm3.\(UUID().uuidString)", urlSession: .shared))
    }

    func testPhrasesAndPathsAreValidatedBeforeAnyAddressIsShown() async throws {
        let store = store()
        do { _ = try await store.previewAddresses(for: .mnemonic(words: Array(words.prefix(11)), options: .standard)); XCTFail("Eleven words were accepted") }
        catch { XCTAssertEqual(error as? WalletError, .invalidMnemonic) }

        let standard = try await store.previewAddresses(for: .mnemonic(words: words, options: .standard))
        let master = try await store.previewAddresses(for: .mnemonic(words: words, options: DerivationOptions(evmDerivationPath: "m")))
        XCTAssertNotNil(master.evm, "the bare master path derives the root key")
        XCTAssertNotEqual(master.evm, standard.evm)
        XCTAssertEqual(master.substrate, standard.substrate, "the EVM path leaves the Substrate account alone")

        for path in ["m/44'/sixty'/0'", "m/44'//0", "m/-1"] {
            do { _ = try await store.previewAddresses(for: .mnemonic(words: words, options: DerivationOptions(evmDerivationPath: path))); XCTFail("\(path) was accepted") }
            catch { XCTAssertEqual(error as? WalletError, .invalidSeed, path) }
        }
    }

    func testBackupsWithUnknownEncodingsOrKeyTypesAreRefused() async throws {
        let store = store()
        let url = try XCTUnwrap(Bundle.module.url(forResource: "validSrKeystore", withExtension: "json"))
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        func variant(content: [String], type: [String]) throws -> Data {
            var json = original
            var encoding = try XCTUnwrap(json["encoding"] as? [String: Any])
            encoding["content"] = content
            encoding["type"] = type
            json["encoding"] = encoding
            return try JSONSerialization.data(withJSONObject: json)
        }
        let cases: [(Data, String)] = try [
            (variant(content: ["pkcs8", "sr25519"], type: ["none"]), "Unsupported encoding."),
            (variant(content: ["raw", "sr25519"], type: ["scrypt", "xsalsa20-poly1305"]), "Unsupported encoding."),
            (variant(content: ["pkcs8"], type: []), "Unsupported encoding."),
            (variant(content: ["pkcs8", "bls12"], type: ["scrypt", "xsalsa20-poly1305"]), "Unsupported key type.")
        ]
        for (data, reason) in cases {
            do { _ = try await store.previewAddresses(for: .json(data: data, password: "test5")); XCTFail("\(reason) backup was accepted") }
            catch { XCTAssertEqual(error as? WalletError, .invalidJSON(reason)) }
        }
    }

    func testSigningWalletsNeedAnUnlockedVaultAndOnlyPhrasesExportAsPhrases() async throws {
        let locked = store()
        do { _ = try await locked.addWallet(name: "Phrase", source: .mnemonic(words: words, options: .standard)); XCTFail("Added a signing wallet without a vault") }
        catch { XCTAssertEqual(error as? WalletError, .vaultLocked) }

        try await locked.initialize(password: password)
        let seeded = try await locked.addWallet(name: "Seed", source: .seed(hex: String(repeating: "46", count: 32), ecosystem: .substrate, options: .standard))
        do { _ = try await locked.exportMnemonic(seeded.id, approval: .password(password)); XCTFail("A raw seed was exported as a phrase") }
        catch { XCTAssertEqual(error as? WalletError, .invalidMnemonic) }

        // Without the vault file the wallet list may only hold watch-only records.
        try FileManager.default.removeItem(at: directory.appendingPathComponent("vault.json"))
        let reopened = store()
        do { _ = try await reopened.wallets(); XCTFail("Signing wallets were listed without a vault") }
        catch { XCTAssertEqual(error as? WalletError, .storage("Signing wallets require an authenticated vault.")) }
    }
}
