import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Codex review 2, finding 1: a wallet's derivation settings written on paper
/// restore it only when typing them back gives the same bytes. Each case
/// starts from the retyped path: the backup the app shows for a stored
/// wallet, typed back the way a keyboard or a reader of the paper would,
/// then imported as Add Wallet ▸ Recovery Phrase does, which offers the
/// account of every password rule that reads the path differently.
///
/// The backup sheet (WalletUI `PaperBackup`, `Fix102UIPaperBackupTests`)
/// sends every non-ASCII path, these failing ones included, to the encrypted
/// export, and leaves a printable-ASCII path to paper, which the last test
/// shows does restore.
final class Fix102EngineRetypingTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("fix102-\(UUID().uuidString)")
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

    /// A stored wallet's settings and what typing its written copy back gives.
    private struct Paper {
        let name: String
        let stored: DerivationOptions
        /// The account whose path paper cannot carry.
        let atRisk: Ecosystem
        let retype: (String) -> String
    }

    private let papers: [Paper] = [
        // Precomposed junction read by NFKD, retyped on a keyboard that decomposes.
        Paper(name: "//café///é under NFKD", stored: DerivationOptions(substrateDerivationPath: "//caf\u{E9}///\u{E9}"),
              atRisk: .substrate, retype: { $0.decomposedStringWithCanonicalMapping }),
        // What paper cannot show is not typed back.
        Paper(name: "zero-width space in the Polkadot password",
              stored: DerivationOptions(substrateDerivationPath: "//polkadot///pass\u{200B}word"),
              atRisk: .substrate, retype: { $0.replacingOccurrences(of: "\u{200B}", with: "") }),
        Paper(name: "zero-width space in a junction", stored: DerivationOptions(substrateDerivationPath: "//polka\u{200B}dot"),
              atRisk: .substrate, retype: { $0.replacingOccurrences(of: "\u{200B}", with: "") }),
        // On paper a no-break space is a space.
        Paper(name: "no-break space in an as-typed password",
              stored: DerivationOptions(substrateDerivationPath: "//polkadot///my\u{A0}pass", substratePasswordRule: .asTyped),
              atRisk: .substrate, retype: { $0.replacingOccurrences(of: "\u{A0}", with: " ") }),
        // A BIP-39 passphrase is read as NFKD, which keeps a zero-width space.
        Paper(name: "zero-width space in the Ethereum password",
              stored: DerivationOptions(substrateDerivationPath: "//polkadot", evmDerivationPath: "m/44'/60'/0'/0/0///pass\u{200B}word"),
              atRisk: .evm, retype: { $0.replacingOccurrences(of: "\u{200B}", with: "") })
    ]

    /// The stored wallet's address for `ecosystem`, as the import previews it.
    private func address(_ wallet: Wallet, _ ecosystem: Ecosystem) throws -> String {
        try WalletKeys.address(XCTUnwrap(wallet.account(for: ecosystem)), prefix: ecosystem == .substrate ? 0 : nil)
    }

    private func previewed(_ candidates: [WalletImportCandidate], _ ecosystem: Ecosystem) -> [String] {
        candidates.compactMap { ecosystem == .substrate ? $0.preview.substrate : $0.preview.evm }
    }

    func testARetypedPathThatIsNotTheSameBytesRestoresNoCandidate() async throws {
        let store = try await unlockedStore()
        // As the app calls it: on the concrete actor an async call would pick
        // WalletCore's one-candidate default instead of the engine's witness.
        let wallets: any WalletServicing = store
        for paper in papers {
            let wallet = try await store.addWallet(name: paper.name, source: .mnemonic(words: words, options: paper.stored))
            // What the backup sheet shows, byte for byte.
            let backup = try await store.exportMnemonic(wallet.id, approval: .password(password))
            XCTAssertTrue(backup.options.substrateDerivationPath.utf8.elementsEqual(paper.stored.substrateDerivationPath.utf8), paper.name)
            XCTAssertTrue(backup.options.evmDerivationPath.utf8.elementsEqual(paper.stored.evmDerivationPath.utf8), paper.name)

            // Typed back from paper, with the import's default rule; the candidates cover the others.
            let retyped = DerivationOptions(
                substrateCryptoType: backup.options.substrateCryptoType,
                substrateDerivationPath: paper.retype(backup.options.substrateDerivationPath),
                evmDerivationPath: paper.retype(backup.options.evmDerivationPath)
            )
            let shownPath = paper.atRisk == .substrate ? backup.options.substrateDerivationPath : backup.options.evmDerivationPath
            let typedPath = paper.atRisk == .substrate ? retyped.substrateDerivationPath : retyped.evmDerivationPath
            XCTAssertFalse(typedPath.utf8.elementsEqual(shownPath.utf8), "\(paper.name): paper does not carry these bytes")
            let candidates = try await wallets.importCandidates(for: .mnemonic(words: backup.words, options: retyped))
            XCTAssertFalse(candidates.isEmpty, paper.name)
            XCTAssertFalse(
                previewed(candidates, paper.atRisk).contains(try address(wallet, paper.atRisk)),
                "\(paper.name): no candidate of the retyped path opens the wallet's \(paper.atRisk) account"
            )

            // The shown bytes themselves do restore it: what paper loses is the difference.
            let exact = try await wallets.importCandidates(for: .mnemonic(words: backup.words, options: backup.options))
            XCTAssertEqual(exact.first?.preview.substrate, try address(wallet, .substrate), paper.name)
            XCTAssertEqual(exact.first?.preview.evm, try address(wallet, .evm), paper.name)
            try await store.deleteWallet(wallet.id)
        }
    }

    func testThePrecomposedCafeRetypingStillRestoresIt() async throws {
        // Only the decomposed retyping of //café///é misses: a keyboard that
        // composes gives the stored bytes back.
        let store = try await unlockedStore()
        let wallets: any WalletServicing = store
        let stored = DerivationOptions(substrateDerivationPath: "//caf\u{E9}///\u{E9}")
        let wallet = try await store.addWallet(name: "café", source: .mnemonic(words: words, options: stored))
        let typed = "//cafe\u{301}///e\u{301}".precomposedStringWithCanonicalMapping
        XCTAssertTrue(typed.utf8.elementsEqual(stored.substrateDerivationPath.utf8))
        let candidates = try await wallets.importCandidates(for: .mnemonic(words: words, options: DerivationOptions(substrateDerivationPath: typed)))
        XCTAssertEqual(candidates.first?.preview.substrate, try address(wallet, .substrate))
    }

    func testAPrintableASCIIPathRetypedRestoresTheSameAccounts() async throws {
        let store = try await unlockedStore()
        let wallets: any WalletServicing = store
        let asciiPaths: [DerivationOptions] = [
            DerivationOptions(substrateDerivationPath: "//hard/soft//1///P@ss~w0rd!#{}", substratePasswordRule: .asTyped),
            DerivationOptions(substrateCryptoType: .ed25519, substrateDerivationPath: "//polkadot///Correct-Horse_42", evmDerivationPath: "m/44'/60'/0'/0/1///P@ss~w0rd!")
        ]
        for stored in asciiPaths {
            let wallet = try await store.addWallet(name: "ASCII", source: .mnemonic(words: words, options: stored))
            let backup = try await store.exportMnemonic(wallet.id, approval: .password(password))
            // Printable ASCII has one spelling: every keyboard types these bytes back.
            let keyboards: [(String) -> String] = [{ $0.decomposedStringWithCanonicalMapping }, { $0.precomposedStringWithCanonicalMapping }]
            for retype in keyboards {
                let retyped = DerivationOptions(
                    substrateCryptoType: backup.options.substrateCryptoType,
                    substrateDerivationPath: retype(backup.options.substrateDerivationPath),
                    evmDerivationPath: retype(backup.options.evmDerivationPath)
                )
                XCTAssertTrue(retyped.substrateDerivationPath.utf8.elementsEqual(stored.substrateDerivationPath.utf8))
                let candidates = try await wallets.importCandidates(for: .mnemonic(words: backup.words, options: retyped))
                XCTAssertEqual(candidates.count, 1, "every rule reads printable ASCII alike")
                XCTAssertEqual(candidates.first?.preview.substrate, try address(wallet, .substrate))
                XCTAssertEqual(candidates.first?.preview.evm, try address(wallet, .evm))
            }
            try await store.deleteWallet(wallet.id)
        }
    }
}
