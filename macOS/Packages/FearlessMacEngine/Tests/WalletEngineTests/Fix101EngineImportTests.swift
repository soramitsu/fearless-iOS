import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// 1.0.1 review findings #10, #11 and #12: which accounts a recovery phrase
/// import offers, which one it stores, and when it adds no account.
final class Fix101EngineImportTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("fix101-\(UUID().uuidString)")
    private let password = "Fixture-Password-42"
    /// The published BIP-39 test phrase (entropy 0x00…00).
    private let words = Array(repeating: "abandon", count: 11) + ["about"]

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    private func unlockedStore() async throws -> EngineStore {
        let store = EngineStore(configuration: .init(
            storageDirectory: root, keychainService: root.lastPathComponent, urlSession: .shared
        ))
        try await store.initialize(password: password)
        return store
    }

    private func substrateKey(_ accounts: [WalletAccount]) throws -> String {
        try XCTUnwrap(accounts.first { $0.ecosystem == .substrate }).publicKey.toHex(includePrefix: true)
    }

    // MARK: #10 The extension 4.2 read the whole secret URI as NFC

    /// Reference accounts from @polkadot/util-crypto 14.0.3 in the Fearless web
    /// 4.2.10 release tree (keyring.createFromUri: keyExtractSuri NFC-normalises
    /// the whole SURI, junctions included) for the phrase above.
    private struct ExtensionAccounts {
        /// Path as typed with a decomposed "é" (e + U+0301).
        let path: String
        /// sr25519 and ed25519 public keys the extension 4.2 opened (whole SURI NFC).
        let nfc: [WalletCore.CryptoType: String]
        /// The same with the junction bytes as typed (iOS, Android, extension 3.0).
        let asTyped: [WalletCore.CryptoType: String]
    }

    private let decomposedJunctionWithPassword = ExtensionAccounts(
        path: "//cafe\u{301}///TREZOR",
        nfc: [
            .sr25519: "0x02a780689cd36e883600418dc7ca773076b58c9c27ad92088824e1dcfac8c81e",
            .ed25519: "0x01d83bb50df8ef063082e5068ee1b61a6e833323fc32cc2b855a0c38b27685c8"
        ],
        asTyped: [
            .sr25519: "0x240ac0d969ad97c749d5d8497fcfd2067fb49d8bb0a6f4d65852fb65f61f3c72",
            .ed25519: "0xf334b393edf7225eb6fd915419821f9536b7ab1e0f7704cce2fe891dedb7ba66"
        ]
    )

    private let decomposedJunctionNoPassword = ExtensionAccounts(
        path: "//cafe\u{301}",
        nfc: [
            .sr25519: "0x5eb0faa884b9d4d74a88f9081bfcf70912dccd454a31aa7c75887abc32aea018",
            .ed25519: "0xddb6b0e89debeec461fbf0637cb2dcc8c51141cfad691aacc51c00a27f7c3975"
        ],
        asTyped: [
            .sr25519: "0x8e95af169aff57e83e5063f2d2653bad4f4348123b29bf495ed93dac0bdc7320",
            .ed25519: "0xd893f359635ab5a2d853b4bc4f7914ef32caec5e81e075f0ba9f29f919c9279f"
        ]
    )

    func testTheJunctionBytesMatchTheReferenceWhenNothingIsNormalised() throws {
        // A precomposed junction is already NFC: every client derives the extension 4.2 account from it.
        for type in [WalletCore.CryptoType.sr25519, .ed25519] {
            let options = DerivationOptions(substrateCryptoType: type, substrateDerivationPath: "//caf\u{e9}///TREZOR")
            let imported = try WalletKeys.importSource(.mnemonic(words: words, options: options))
            XCTAssertEqual(try substrateKey(imported.accounts), decomposedJunctionWithPassword.nfc[type], "\(type)")
        }
    }

    func testTheEarlierExtensionCandidateNormalisesADecomposedJunction() throws {
        for vector in [decomposedJunctionWithPassword, decomposedJunctionNoPassword] {
            XCTAssertNotNil(vector.path.range(of: "e\u{301}", options: .literal), "the fixture keeps its decomposed bytes")
            for type in [WalletCore.CryptoType.sr25519, .ed25519] {
                let options = DerivationOptions(substrateCryptoType: type, substrateDerivationPath: vector.path)
                let candidates = try WalletKeys.candidates(.mnemonic(words: words, options: options))
                // NFKD and as typed read an ASCII password and the junction alike: one account.
                XCTAssertEqual(candidates.map(\.options.substratePasswordRule), [.nfkd, .nfc], "\(vector.path) \(type)")
                XCTAssertEqual(
                    try candidates.map { try substrateKey($0.accounts) },
                    try [XCTUnwrap(vector.asTyped[type]), XCTUnwrap(vector.nfc[type])]
                )
                for candidate in candidates {
                    XCTAssertTrue(candidate.options.substrateDerivationPath.utf8.elementsEqual(vector.path.utf8))
                }
                for rule in [SubstratePasswordRule.nfkd, .asTyped] {
                    var ruled = options
                    ruled.substratePasswordRule = rule
                    let imported = try WalletKeys.importSource(.mnemonic(words: words, options: ruled))
                    XCTAssertEqual(try substrateKey(imported.accounts), vector.asTyped[type], "\(rule) keeps the junction as typed")
                }
            }
        }
    }

    func testAStoredExtensionAccountWithANormalisedJunctionBacksUpAndRestores() async throws {
        let store = try await unlockedStore()
        for vector in [decomposedJunctionWithPassword, decomposedJunctionNoPassword] {
            let options = DerivationOptions(substrateDerivationPath: vector.path, substratePasswordRule: .nfc)
            let wallet = try await store.addWallet(name: "4.2", source: .mnemonic(words: words, options: options))
            XCTAssertEqual(try substrateKey(wallet.accounts), vector.nfc[.sr25519])
            let backup = try await store.exportMnemonic(wallet.id, approval: .password(password))
            XCTAssertEqual(backup.options.substratePasswordRule, .nfc, "the rule changed the junction, so it is kept")
            XCTAssertTrue(backup.options.substrateDerivationPath.utf8.elementsEqual(vector.path.utf8))
            let restored = try WalletKeys.importSource(.mnemonic(words: backup.words, options: backup.options))
            XCTAssertEqual(restored.accounts, wallet.accounts)
            try await store.deleteWallet(wallet.id)
        }
        // A rule that changes neither the junctions nor the salt is not recorded.
        let ascii = DerivationOptions(substrateDerivationPath: "//polkadot///TREZOR", substratePasswordRule: .nfc)
        let secret = try XCTUnwrap(WalletKeys.importSource(.mnemonic(words: words, options: ascii)).secret)
        XCTAssertNil(try JSONEncoder().encode(secret).range(of: Data("passwordRule".utf8)))
    }

    // MARK: #11 The requested rule is the first candidate

    func testTheRequestedRuleIsPreviewedAndImportedEvenWhenAnotherRuleReadsTheSame() async throws {
        // A precomposed password: as typed and NFC salt the same bytes, NFKD differs.
        let phrase = "abandon amount liar amount expire adjust cage candy arch gather drum bullet absurd math era live bid rhythm alien crouch range attend journey unaware"
            .components(separatedBy: " ")
        let path = "//polkadot///p\u{e4}ssw\u{f6}rd \u{ff26}\u{ff37}"
        let nfkd = "15YT6YYiKHcsKb5E5ECu7Ghn4ibtjXus9548Xo6zs8v8tPFe"
        let nfc = "15yeAVrXZjrvnMFFMUYnQrE8XwJycrPgATcBcUDi3WUA3xbg"
        let store = try await unlockedStore()
        // As the app calls it: on the concrete actor an async call would pick
        // WalletCore's one-candidate default instead of the engine's witness.
        let wallets: any WalletServicing = store
        for (requested, expected) in [(SubstratePasswordRule.asTyped, [nfc, nfkd]), (.nfc, [nfc, nfkd]), (.nfkd, [nfkd, nfc])] {
            let source = WalletImportSource.mnemonic(
                words: phrase, options: DerivationOptions(substrateDerivationPath: path, substratePasswordRule: requested)
            )
            let candidates = try await wallets.importCandidates(for: source)
            XCTAssertEqual(candidates.map(\.preview.substrate), expected, "\(requested)")
            XCTAssertEqual(candidates.first?.options.substratePasswordRule, requested, "the first candidate is the source itself")
            XCTAssertTrue(try XCTUnwrap(candidates.first).options.substrateDerivationPath.utf8.elementsEqual(path.utf8))
            let preview = try await store.previewAddresses(for: source)
            XCTAssertEqual(candidates.first?.preview, preview)
            // What the confirmation shows first is what importing the source stores.
            let wallet = try await store.addWallet(name: requested.rawValue, source: source)
            XCTAssertEqual(try WalletKeys.address(XCTUnwrap(wallet.account(for: .substrate)), prefix: 0), candidates.first?.preview.substrate)
            try await store.deleteWallet(wallet.id)
        }
    }

    // MARK: #12 Accounts already held across multiple wallets

    func testAPhraseWhoseAccountsAreHeldByOtherWalletsAddsNoWallet() async throws {
        let store = try await unlockedStore()
        // import12-ascii in substrate-password-vectors.json: the mini secret of this phrase with
        // the password TREZOR, and the phrase's published BIP-44 Ethereum key m/44'/60'/0'/0/0.
        let substrate = try await store.addWallet(name: "Polkadot key", source: .seed(
            hex: "b43c67f1b354a8c17e73d8b483f349f3a3549a4ee730ef08fbbd577d4decf064",
            ecosystem: .substrate,
            options: DerivationOptions(substrateDerivationPath: "//polkadot")
        ))
        let evm = try await store.addWallet(name: "Ethereum key", source: .seed(
            hex: "1ab42cc412b618bdea3a599e3c9bae199ebf030895b039e9db1e30dafb12b727",
            ecosystem: .evm,
            options: .standard
        ))
        let solana = try await store.addWallet(name: "Solana address", source: .watchOnly(
            substrateAddress: nil, evmAddress: nil, solanaAddress: "7zSmbu6gKkb6HB7UDPtHYjwCWuBHU1D4TpNZFm4sndQe"
        ))
        let source = WalletImportSource.mnemonic(words: words, options: DerivationOptions(substrateDerivationPath: "//polkadot///TREZOR"))
        let accounts = try WalletKeys.importSource(source).accounts
        XCTAssertEqual(accounts.first { $0.ecosystem == .substrate }, substrate.account(for: .substrate), "fixture precondition")
        XCTAssertEqual(accounts.first { $0.ecosystem == .evm }?.publicKey, evm.account(for: .evm)?.publicKey, "fixture precondition")
        XCTAssertEqual(accounts.first { $0.ecosystem == .solana }?.publicKey, solana.account(for: .solana)?.publicKey)
        let phrase = try await store.addWallet(name: "Phrase", source: source)
        let bitcoin = try XCTUnwrap(phrase.account(for: .bitcoin))
        try await store.deleteWallet(phrase.id)

        // The same passphrase opens an existing Bitcoin account under a different Polkadot path.
        let kusamaSource = WalletImportSource.mnemonic(
            words: words, options: DerivationOptions(substrateDerivationPath: "//kusama///TREZOR")
        )
        let kusama = try await store.addWallet(name: "Kusama path", source: kusamaSource)
        XCTAssertEqual(kusama.account(for: .evm)?.publicKey, evm.account(for: .evm)?.publicKey)
        XCTAssertEqual(kusama.account(for: .bitcoin), bitcoin)
        do {
            _ = try await store.addWallet(name: "Phrase", source: source)
            XCTFail("a phrase whose every account is already held was added")
        } catch { XCTAssertEqual(error as? WalletError, .duplicateWallet(existing: substrate.id)) }
        let stored = try await store.wallets()
        XCTAssertEqual(stored.map(\.id), [substrate.id, evm.id, solana.id, kusama.id])

        // One wallet holding every account is still reported as the duplicate.
        do {
            _ = try await store.addWallet(name: "Again", source: kusamaSource)
            XCTFail("the same phrase and path were added twice")
        } catch { XCTAssertEqual(error as? WalletError, .duplicateWallet(existing: kusama.id)) }
    }
}
