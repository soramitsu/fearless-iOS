import Foundation
import RobinHood
import SSFModels
import UIKit
import XCTest
@testable import fearless

private typealias Provisioning = UniversalWalletAccountProvisioning

/// The accounts the test phrase derives, without the app's descriptor store.
private func completed(_ wallet: fearless.MetaAccountModel) throws -> fearless.MetaAccountModel {
    try Provisioning.addingMissingAppOwnedAccounts(
        to: wallet, mnemonic: BitcoinTestWallet.mnemonic, descriptorStore: nil
    )
}

private func isComplete(_ wallet: fearless.MetaAccountModel) -> Bool {
    Provisioning.missingSlots(in: wallet).isEmpty
}

private func tonAccount(_ byte: UInt8) -> ChainAccountModel {
    ChainAccountModel(
        chainId: UniversalWalletRegistry.tonMainnetRegistryEntry.chainId,
        accountId: Data(repeating: byte, count: 32), publicKey: Data(repeating: byte, count: 32),
        cryptoType: CryptoType.ed25519.rawValue, ethereumBased: false
    )
}

/// After an unlock every wallet with a stored phrase gets its missing accounts, not only the selected one.
@MainActor
final class AllWalletsEnrollmentTests: CoordinatorContractCase {
    private lazy var selected = CoordinatorLifecycleFixture.wallet()
    private lazy var second = CoordinatorLifecycleFixture.wallet(id: "second-wallet")
    private lazy var third = CoordinatorLifecycleFixture.wallet(id: "third-wallet")

    private func ready(others: [fearless.MetaAccountModel]) throws -> CoordinatorLifecycleFixture {
        let f = try fixture(wallet: selected, others: others)
        f.mnemonic.configure(.success(BitcoinTestWallet.mnemonic))
        f.provisioning.configure(derivation: completed)
        return f
    }

    func testUnlock_whenOtherWalletsLackAccounts_thenEveryWalletGetsThemAndSelectionStays() async throws {
        let f = try ready(others: [second, third])
        try XCTUnwrap(f.coordinator).setup()

        for wallet in [selected, second, third] {
            let stored = try await f.stored(wallet.metaId, when: isComplete)
            XCTAssertEqual(stored, try completed(wallet), wallet.metaId)
        }
        await f.wait { f.settings.value.map(isComplete) == true }
        await f.drain()
        XCTAssertEqual(f.settings.value?.metaId, selected.metaId)
        XCTAssertEqual(Set(f.account.wallets.map(\.metaId)), [selected.metaId], "Balance updates follow the selected wallet")
        let reloaded: fearless.MetaAccountModel? = try await withCheckedThrowingContinuation { continuation in
            f.settings.setup(runningCompletionIn: .main) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(reloaded?.metaId, selected.metaId, "The store still has the same wallet selected")
    }

    func testUnlock_whenOneWalletFailsAndOneHasNoPhrase_thenTheOthersStillGetTheirAccounts() async throws {
        let last = CoordinatorLifecycleFixture.wallet(id: "zz-last-wallet")
        let f = try ready(others: [second, third, last])
        f.mnemonic.configure(.failure(NSError(domain: "keychain", code: 1)), for: second.metaId)
        f.mnemonic.configure(.success(nil), for: third.metaId)
        try XCTUnwrap(f.coordinator).setup()

        _ = try await f.stored(last.metaId, when: isComplete)
        _ = try await f.stored(selected.metaId, when: isComplete)
        await f.drain()
        let failed = try await f.stored(second.metaId)
        let withoutPhrase = try await f.stored(third.metaId)
        XCTAssertEqual(failed, second)
        XCTAssertEqual(withoutPhrase, third)
    }

    func testUnlock_whenAWalletLacksNothing_thenItsPhraseIsNotRead() async throws {
        let full = try completed(second)
        let f = try ready(others: [full, third])
        try XCTUnwrap(f.coordinator).setup()

        _ = try await f.stored(third.metaId, when: isComplete)
        await f.drain()
        XCTAssertFalse(f.mnemonic.wallets.contains { $0.metaId == full.metaId })
    }

    func testOtherWallets_whenTheAppIsNotJustUnlocked_thenNoPhraseIsRead() async throws {
        let f = try ready(others: [second])
        f.unlock.close()
        try XCTUnwrap(f.coordinator).setup()
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        f.center.post(name: .walletAuthorizedUnlock, object: nil)
        await f.drain()
        XCTAssertTrue(f.mnemonic.wallets.isEmpty)

        f.unlock.recordUnlock()
        f.center.post(name: .walletAuthorizedUnlock, object: nil)
        _ = try await f.stored(second.metaId, when: isComplete)
    }

    func testBitcoinAccountFromItsOwnPhrase_whenOtherAccountsAreMissing_thenGetsItsDescriptorInTheSamePass() async throws {
        let phrase = "legal winner thank year wave sausage worth useful legal winner thank yellow"
        let key = try UniversalWalletSlot.bitcoinMainnet.publicKey(for: UniversalWalletSecret(mnemonic: phrase, passphrase: ""))
        let bitcoin = ChainAccountModel(
            chainId: UniversalWalletSlot.bitcoinMainnet.chainId, accountId: key, publicKey: key,
            cryptoType: UniversalWalletSlot.bitcoinMainnet.cryptoType.rawValue, ethereumBased: false
        )
        let own = second.replacingChainAccounts([bitcoin])
        let f = try ready(others: [own])
        f.slotSecrets.phrases = [own.metaId: phrase]
        f.mnemonic.configure(.failure(NSError(domain: "keychain", code: 1)), for: own.metaId)
        try XCTUnwrap(f.coordinator).setup()

        await f.drain()
        XCTAssertTrue(f.descriptors.hasDescriptor(walletId: own.metaId, network: .mainnet, accountPublicKey: key))
    }

    func testForeground_whenTheWindowIsOpen_thenOnlyTheSelectedWalletIsRetried() async throws {
        let f = try ready(others: [second])
        f.unlock.close()
        try XCTUnwrap(f.coordinator).setup()
        await f.drain()
        f.unlock.recordUnlock()
        f.center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        _ = try await f.stored(selected.metaId, when: isComplete)
        await f.drain()
        XCTAssertEqual(f.mnemonic.wallets.map(\.metaId), [selected.metaId])
    }

    func testWalletSelectedWhileItsAccountsAreMade_thenTheAppShowsThem() async throws {
        let f = try ready(others: [second])
        f.mnemonic.configure(.success(nil), for: selected.metaId)
        let gate = f.gate()
        f.mnemonic.configure(.success(BitcoinTestWallet.mnemonic), gate: gate)
        try XCTUnwrap(f.coordinator).setup()
        await f.wait { f.mnemonic.wallets.count == 2 }

        try f.select(second)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        gate.signal()
        gate.signal()

        await f.wait { f.settings.value.map(isComplete) == true }
        XCTAssertEqual(f.settings.value, try completed(second))
        await f.wait { f.account.wallets.last.map(isComplete) == true }
        XCTAssertEqual(f.account.wallets.last?.metaId, second.metaId)
    }

    func testWalletRenamedWhileItsAccountsAreMade_thenBothChangesAreKept() async throws {
        let f = try ready(others: [])
        let gate = f.gate()
        f.mnemonic.configure(.success(BitcoinTestWallet.mnemonic), gate: gate)
        try XCTUnwrap(f.coordinator).updateOnAccountChange()
        await f.wait { f.mnemonic.wallets.count == 1 }
        let renamed = selected.replacingName("User's new wallet name")
        try f.select(renamed)
        gate.signal()

        await f.wait { f.settings.value.map(isComplete) == true }
        XCTAssertEqual(f.settings.value, try completed(renamed))
        let stored = try await f.stored(selected.metaId)
        XCTAssertEqual(stored, try completed(renamed))
    }
}

/// `SelectedWalletSettings.addMissingAccounts` only ever adds what the stored wallet lacks.
@MainActor
final class MissingAccountSaveTests: XCTestCase {
    private lazy var wallet = CoordinatorLifecycleFixture.wallet()

    private func makeSettings(_ stored: fearless.MetaAccountModel) throws -> SelectedWalletSettings {
        let settings = SelectedWalletSettings(storageFacade: UserDataStorageTestFacade(), operationQueue: OperationQueue())
        try AccountCreationHelper.selectMetaAccount(stored, settings: settings)
        return settings
    }

    private func add(
        _ enrolled: fearless.MetaAccountModel, to settings: SelectedWalletSettings
    ) async throws -> fearless.MetaAccountModel {
        try await withCheckedThrowingContinuation { continuation in
            settings.addMissingAccounts(from: enrolled) {
                XCTAssertTrue(Thread.isMainThread)
                continuation.resume(with: $0)
            }
        }
    }

    func testAccountsOfTheSelectedWallet_whenAdded_thenAreStoredAndShown() async throws {
        let settings = try makeSettings(wallet)
        let saved = try await add(try completed(wallet), to: settings)
        XCTAssertEqual(saved, try completed(wallet))
        XCTAssertEqual(settings.value, saved)
        let reloaded: fearless.MetaAccountModel? = try await withCheckedThrowingContinuation { continuation in
            settings.setup(runningCompletionIn: .main) { continuation.resume(with: $0) }
        }
        XCTAssertEqual(reloaded, saved)
    }

    func testTonAccountFromAnotherPhrase_whenAccountsAreAdded_thenIsKept() async throws {
        let own = tonAccount(0x55)
        let stored = wallet.replacingChainAccounts([own])
        let saved = try await add(try completed(wallet), to: try makeSettings(stored))
        XCTAssertTrue(isComplete(saved))
        XCTAssertEqual(UniversalWalletSlot.ton.storedAccount(in: saved), own)
    }

    func testSeparatelyImportedTonWallet_whenAccountsAreAdded_thenGetsNoSecondTonAccount() throws {
        var stored = wallet
        stored.legacyTonAccount = try LegacyNativeTonFixture.account()
        let filled = Provisioning.fillingMissingAccounts(in: stored, from: try completed(wallet))
        XCTAssertNil(UniversalWalletSlot.ton.storedAccount(in: filled))
        XCTAssertEqual(filled.legacyTonAccount, stored.legacyTonAccount)
        XCTAssertNotNil(UniversalWalletSlot.solana.storedAccount(in: filled))
    }

    func testAccountsOfAnotherRootOrWallet_whenAdded_thenNothingChanges() throws {
        let enrolled = try completed(AccountGenerator.generateMetaAccount())
        XCTAssertEqual(Provisioning.fillingMissingAccounts(in: wallet, from: enrolled), wallet)
        let sameId = fearless.MetaAccountModel(
            metaId: wallet.metaId, name: wallet.name, substrateAccountId: Data(repeating: 0x77, count: 32),
            substrateCryptoType: 0, substratePublicKey: Data(repeating: 0x77, count: 32),
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: enrolled.chainAccounts,
            assetKeysOrder: nil, canExportEthereumMnemonic: true, unusedChainIds: nil,
            selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [],
            hasBackup: true, favouriteChainIds: []
        )
        XCTAssertEqual(Provisioning.fillingMissingAccounts(in: wallet, from: sameId), wallet)
    }

    func testRemovedWallet_whenItsAccountsArrive_thenNothingIsStored() async throws {
        let settings = try makeSettings(wallet)
        do {
            _ = try await add(try completed(CoordinatorLifecycleFixture.wallet(id: "removed")), to: settings)
            XCTFail("A wallet that is gone must not come back")
        } catch PersistentValueSettingsError.missingValue {}
        XCTAssertEqual(settings.value, wallet)
        let stored = try await AccountRepositoryFactory(storageFacade: settings.storageFacade)
            .createMetaAccountRepository(for: nil, sortDescriptors: []).fetchAllAsync()
        XCTAssertEqual(stored, [wallet])
    }
}

/// The accounts added when the user opens TonConnect on a wallet without a TON account.
@MainActor
final class UniversalWalletAccountEnrollerTests: XCTestCase {
    private lazy var wallet = CoordinatorLifecycleFixture.wallet()

    private func enroll(
        _ response: Swift.Result<String?, Error>,
        provision: @escaping UniversalWalletAccountEnroller.Provision
    ) async throws -> (Swift.Result<fearless.MetaAccountModel, Error>, SelectedWalletSettings) {
        let settings = SelectedWalletSettings(storageFacade: UserDataStorageTestFacade(), operationQueue: OperationQueue())
        try AccountCreationHelper.selectMetaAccount(wallet, settings: settings)
        let mnemonic = CoordinatorMnemonicProbe()
        mnemonic.configure(response)
        let enroller = UniversalWalletAccountEnroller(
            walletSettings: settings, secretProvider: mnemonic, provision: provision
        )
        let result = await withCheckedContinuation { continuation in
            enroller.addMissingAccounts(to: wallet) {
                XCTAssertTrue(Thread.isMainThread)
                continuation.resume(returning: $0)
            }
        }
        XCTAssertEqual(mnemonic.wallets, [wallet])
        return (result, settings)
    }

    func testStoredPhrase_whenAccountsAreRequested_thenTheyAreStoredAndShown() async throws {
        let (result, settings) = try await enroll(.success(BitcoinTestWallet.mnemonic)) { wallet, root in
            XCTAssertEqual(root.mnemonic, BitcoinTestWallet.mnemonic)
            return try completed(wallet)
        }
        XCTAssertEqual(try result.get(), try completed(wallet))
        XCTAssertEqual(settings.value, try completed(wallet))
    }

    func testNoStoredPhrase_whenAccountsAreRequested_thenThePhraseIsAskedFor() async throws {
        let (result, settings) = try await enroll(.success(nil)) { wallet, _ in
            XCTFail("Nothing to derive from")
            return wallet
        }
        XCTAssertThrowsError(try result.get()) {
            XCTAssertTrue(ChainAssetListPresenter.requiresUniversalWalletRecoveryImport(for: $0))
        }
        XCTAssertEqual(settings.value, wallet)
    }

    func testUnreadableKeychain_whenAccountsAreRequested_thenItIsNotCalledAMissingPhrase() async throws {
        let (result, settings) = try await enroll(.failure(NSError(domain: "keychain", code: 7))) { wallet, _ in wallet }
        XCTAssertThrowsError(try result.get()) {
            XCTAssertEqual(($0 as NSError).code, 7)
            XCTAssertFalse(ChainAssetListPresenter.requiresUniversalWalletRecoveryImport(for: $0))
        }
        XCTAssertEqual(settings.value, wallet)
    }
}
