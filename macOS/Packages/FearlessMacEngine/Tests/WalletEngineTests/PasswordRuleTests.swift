import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

/// Review L8: a recovery phrase whose Substrate `///password` an earlier
/// Fearless client salted by NFC or as typed must still open that account.
/// Expected values come from the shared `substrate-password-vectors.json`
/// (same SHA-256 on iOS, Android and web).
final class PasswordRuleTests: XCTestCase {
    private struct VectorSet: Decodable { let vectors: [Vector] }
    private struct Vector: Decodable {
        struct Account: Decodable { let publicKey, ss58Polkadot: String }
        struct RuleAccounts: Decodable {
            let miniSecret: String
            let sr25519, ed25519, ecdsa: Account

            func account(_ type: WalletCore.CryptoType) -> Account {
                switch type {
                case .sr25519: return sr25519
                case .ed25519: return ed25519
                case .ecdsa: return ecdsa
                }
            }
        }

        let id, mnemonic, derivationPath: String
        let rulesAgree: Bool
        let accounts: [String: RuleAccounts]

        var words: [String] { mnemonic.components(separatedBy: " ") }
        func expected(_ rule: SubstratePasswordRule) throws -> RuleAccounts {
            try XCTUnwrap(accounts[rule.rawValue], "\(id) has no \(rule.rawValue) accounts")
        }

        /// The rules whose mini secrets differ, in nfkd, nfc, as-typed order.
        func distinctRules() throws -> [SubstratePasswordRule] {
            var seen: [String] = []
            return try SubstratePasswordRule.allCases.filter { rule in
                let secret = try expected(rule).miniSecret
                guard !seen.contains(secret) else { return false }
                seen.append(secret)
                return true
            }
        }
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let password = "Fixture-Password-42"

    private var configuration: WalletEngineConfiguration {
        .init(storageDirectory: root, keychainService: root.lastPathComponent, urlSession: .shared)
    }

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    private func vectors() throws -> [Vector] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "substrate-password-vectors", withExtension: "json"))
        let set = try JSONDecoder().decode(VectorSet.self, from: Data(contentsOf: url))
        XCTAssertEqual(set.vectors.count, 5)
        return set.vectors
    }

    func testEveryRuleOpensThePublishedAccountForEverySigningScheme() throws {
        for row in try vectors() {
            for rule in SubstratePasswordRule.allCases {
                let expected = try row.expected(rule)
                for type in WalletCore.CryptoType.allCases {
                    let options = DerivationOptions(
                        substrateCryptoType: type, substrateDerivationPath: row.derivationPath, substratePasswordRule: rule
                    )
                    let imported = try WalletKeys.importSource(.mnemonic(words: row.words, options: options))
                    let account = try XCTUnwrap(imported.accounts.first { $0.ecosystem == .substrate })
                    XCTAssertEqual(account.publicKey.toHex(includePrefix: true), expected.account(type).publicKey, "\(row.id) \(rule) \(type)")
                    XCTAssertEqual(try WalletKeys.address(account, prefix: 0), expected.account(type).ss58Polkadot, "\(row.id) \(rule) \(type)")
                }
            }
        }
    }

    func testCandidatesListOneAccountPerDistinctRuleCurrentRuleFirst() throws {
        for row in try vectors() {
            let source = WalletImportSource.mnemonic(
                words: row.words, options: DerivationOptions(substrateDerivationPath: row.derivationPath)
            )
            let candidates = try WalletKeys.candidates(source)
            let rules = candidates.map(\.options.substratePasswordRule)
            XCTAssertEqual(rules, try row.distinctRules(), row.id)
            XCTAssertEqual(rules.first, .nfkd, row.id)
            if row.rulesAgree { XCTAssertEqual(rules, [.nfkd], row.id) }
            for candidate in candidates {
                let substrate = try XCTUnwrap(candidate.accounts.first { $0.ecosystem == .substrate })
                let expected = try row.expected(candidate.options.substratePasswordRule).sr25519
                XCTAssertEqual(try WalletKeys.address(substrate, prefix: 0), expected.ss58Polkadot, row.id)
                // The EVM account does not depend on the Substrate password.
                XCTAssertEqual(candidate.accounts.first { $0.ecosystem == .evm }, candidates[0].accounts.first { $0.ecosystem == .evm })
                XCTAssertEqual(candidate.options.substrateDerivationPath.utf8.elementsEqual(row.derivationPath.utf8), true)
            }
            XCTAssertEqual(Set(candidates.compactMap { $0.accounts.first { $0.ecosystem == .substrate } }).count, candidates.count)
        }
    }

    func testCandidatesOfOtherSourcesAndPathsWithoutPassword() throws {
        let words = Array(repeating: "abandon", count: 11) + ["about"]
        for path in ["", "//polkadot", "//polkadot///ascii-only"] {
            let candidates = try WalletKeys.candidates(.mnemonic(words: words, options: .init(substrateDerivationPath: path)))
            XCTAssertEqual(candidates.map(\.options.substratePasswordRule), [.nfkd], path)
        }
        let seed = try WalletKeys.candidates(.seed(
            hex: String(repeating: "11", count: 32), ecosystem: .substrate,
            options: .init(substrateDerivationPath: "//polkadot///p\u{e4}ss")
        ))
        XCTAssertEqual(seed.count, 1)
        let watch = try WalletKeys.candidates(.watchOnly(substrateAddress: nil, evmAddress: "0x0000000000000000000000000000000000000001"))
        XCTAssertEqual(watch.count, 1)
        XCTAssertEqual(watch[0].options, .standard)
    }

    func testCreatedPhraseAlwaysUsesNFKD() throws {
        let row = try XCTUnwrap(vectors().first { !$0.rulesAgree })
        let legacy = DerivationOptions(substrateDerivationPath: row.derivationPath, substratePasswordRule: .asTyped)
        let created = try WalletKeys.importSource(.created(words: row.words, options: legacy))
        let account = try XCTUnwrap(created.accounts.first { $0.ecosystem == .substrate })
        XCTAssertEqual(try WalletKeys.address(account, prefix: 0), try row.expected(.nfkd).sr25519.ss58Polkadot)
        XCTAssertEqual(try XCTUnwrap(created.secret).mnemonicBackup().options.substratePasswordRule, .nfkd)
    }

    func testStoredLegacyWalletExportsItsRuleAndRestoresTheSameAccounts() async throws {
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        var checked = 0
        for row in try vectors() where !row.rulesAgree {
            for rule in try row.distinctRules() where rule != .nfkd {
                let options = DerivationOptions(substrateDerivationPath: row.derivationPath, substratePasswordRule: rule)
                let wallet = try await store.addWallet(name: row.id, source: .mnemonic(words: row.words, options: options))
                let address = try WalletKeys.address(XCTUnwrap(wallet.account(for: .substrate)), prefix: 0)
                XCTAssertEqual(address, try row.expected(rule).sr25519.ss58Polkadot, "\(row.id) \(rule)")

                let backup = try await store.exportMnemonic(wallet.id, approval: .password(password))
                XCTAssertEqual(backup.options.substratePasswordRule, rule, "\(row.id) \(rule)")
                XCTAssertTrue(backup.options.substrateDerivationPath.utf8.elementsEqual(row.derivationPath.utf8))
                XCTAssertTrue(backup.needsDerivationDetails)
                let restored = try WalletKeys.importSource(.mnemonic(words: backup.words, options: backup.options))
                XCTAssertEqual(restored.accounts, wallet.accounts, "\(row.id) \(rule)")
                try await store.deleteWallet(wallet.id)
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 4)
    }

    func testEachRuleOfOnePhraseIsItsOwnWalletButNeverTwice() async throws {
        let row = try XCTUnwrap(vectors().first { $0.id == "default24-unicode-decomposed-input" })
        let store = EngineStore(configuration: configuration)
        try await store.initialize(password: password)
        var added: [Wallet] = []
        for rule in try row.distinctRules() {
            let options = DerivationOptions(substrateDerivationPath: row.derivationPath, substratePasswordRule: rule)
            try await added.append(store.addWallet(name: rule.rawValue, source: .mnemonic(words: row.words, options: options)))
        }
        XCTAssertEqual(added.count, 3, "the current account is on this Mac; the earlier ones can still be added")
        for (rule, wallet) in zip(try row.distinctRules(), added) {
            let options = DerivationOptions(substrateDerivationPath: row.derivationPath, substratePasswordRule: rule)
            do {
                _ = try await store.addWallet(name: "again", source: .mnemonic(words: row.words, options: options))
                XCTFail("\(rule) added twice")
            } catch { XCTAssertEqual(error as? WalletError, .duplicateWallet(existing: wallet.id)) }
        }
        let evm = try XCTUnwrap(added[0].account(for: .evm))
        do {
            _ = try await store.addWallet(
                name: "watch", source: .watchOnly(substrateAddress: nil, evmAddress: WalletKeys.address(evm, prefix: nil))
            )
            XCTFail("an address every wallet already holds was added")
        } catch { XCTAssertEqual(error as? WalletError, .duplicateWallet(existing: added[0].id)) }
    }

    func testARuleFromALaterVersionStillOpensAndSignsButRefusesABackup() throws {
        let row = try XCTUnwrap(vectors().first { !$0.rulesAgree })
        let secret = try XCTUnwrap(WalletKeys.importSource(.mnemonic(
            words: row.words, options: DerivationOptions(substrateDerivationPath: row.derivationPath, substratePasswordRule: .nfc)
        )).secret)
        let json = try XCTUnwrap(String(data: JSONEncoder().encode(secret), encoding: .utf8))
        XCTAssertTrue(json.contains(#""passwordRule":"nfc""#))
        let future = json.replacingOccurrences(of: #""passwordRule":"nfc""#, with: #""passwordRule":"nfd2031""#)
        let decoded = try JSONDecoder().decode(WalletSecret.self, from: Data(future.utf8))
        XCTAssertEqual(try decoded.accounts(), try secret.accounts())
        XCTAssertNoThrow(try decoded.sign(Data("payload".utf8), ecosystem: .substrate))
        XCTAssertThrowsError(try decoded.mnemonicBackup())
    }

    func testSecretsWrittenBeforeTheRuleExistedReadAsNFKD() throws {
        let row = try XCTUnwrap(vectors().first { !$0.rulesAgree })
        let options = DerivationOptions(substrateDerivationPath: row.derivationPath)
        let secret = try XCTUnwrap(WalletKeys.importSource(.mnemonic(words: row.words, options: options)).secret)
        let encoded = try JSONEncoder().encode(secret)
        XCTAssertNil(encoded.range(of: Data("passwordRule".utf8)), "An NFKD record keeps its earlier shape")
        let decoded = try JSONDecoder().decode(WalletSecret.self, from: encoded)
        XCTAssertEqual(try decoded.mnemonicBackup().options.substratePasswordRule, .nfkd)

        let legacy = try XCTUnwrap(WalletKeys.importSource(.mnemonic(
            words: row.words, options: DerivationOptions(substrateDerivationPath: row.derivationPath, substratePasswordRule: .nfc)
        )).secret)
        let legacyDecoded = try JSONDecoder().decode(WalletSecret.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(try legacyDecoded.mnemonicBackup().options.substratePasswordRule, .nfc)
    }

    func testDerivationOptionsDecodeWithoutARule() throws {
        let json = Data(#"{"substrateCryptoType":"ed25519","substrateDerivationPath":"//a","evmDerivationPath":"m/44'/60'/0'/0/0"}"#.utf8)
        let options = try JSONDecoder().decode(DerivationOptions.self, from: json)
        XCTAssertEqual(options, DerivationOptions(substrateCryptoType: .ed25519, substrateDerivationPath: "//a"))
        let roundTrip = try JSONDecoder().decode(
            DerivationOptions.self,
            from: JSONEncoder().encode(DerivationOptions(substratePasswordRule: .asTyped))
        )
        XCTAssertEqual(roundTrip.substratePasswordRule, .asTyped)
    }
}
