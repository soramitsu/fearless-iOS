import XCTest
@testable import fearless

final class StakingMainLifecycleContractTests: XCTestCase {
    func testInitialSelectionBindsWalletToConfiguredChain() throws {
        let fixture = try StakingMainFixture()
        XCTAssertEqual(fixture.interactor.selectedChainAsset, fixture.asset)
        XCTAssertEqual(fixture.interactor.selectedAccount?.accountId, try fixture.account())
    }

    func testMissingWalletDoesNotInventSelectedAccountOrChain() throws {
        let fixture = try StakingMainFixture(hasWallet: false)
        XCTAssertNil(fixture.interactor.selectedAccount); XCTAssertNil(fixture.interactor.selectedChainAsset)
    }

    func testMissingAssetDoesNotInventSelectedAccountOrChain() throws {
        let fixture = try StakingMainFixture(hasAsset: false)
        XCTAssertNil(fixture.interactor.selectedAccount); XCTAssertNil(fixture.interactor.selectedChainAsset)
    }

    func testSetupWithoutRuntimeStillPublishesKnownAccountAndChain() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.setup()
        XCTAssertEqual(fixture.output.chains, [fixture.asset]); XCTAssertEqual(
            fixture.output.addresses,
            [try fixture.address()]
        )
        XCTAssertEqual(fixture.output.rewardAssets.compactMap { $0 }, [fixture.asset])
    }

    func testSetupAttachesOnlyTheSelectedRemoteChainAndAccount() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.setup()
        XCTAssertEqual(fixture.remote.attaches.map(\.chain), [fixture.asset.chain.chainId])
        XCTAssertEqual(fixture.updating.accounts, [try fixture.account()])
        XCTAssertEqual(fixture.updating.chains, [fixture.asset.chain.chainId])
    }

    func testRepeatedSetupDoesNotLeakRemoteSubscriptions() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.setup(); fixture.interactor.setup()
        XCTAssertEqual(fixture.remote.attaches.count - fixture.remote.detaches.count, 1)
    }

    func testRepeatedSetupStartsRewardServicesOnce() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.setup(); fixture.interactor.setup()
        XCTAssertEqual(fixture.era.setups, 1); XCTAssertEqual(fixture.reward.setups, 1)
    }

    func testDestroyingInteractorDetachesItsExactRemoteSubscription() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.setup()
        let request = try XCTUnwrap(fixture.remote.attaches.first)
        weak var interactor = fixture.interactor
        fixture.interactor = nil
        XCTAssertNil(interactor)
        XCTAssertEqual(fixture.remote.detaches.map(\.id), [request.id])
        XCTAssertEqual(fixture.remote.detaches.map(\.chain), [fixture.asset.chain.chainId])
        XCTAssertEqual(fixture.updating.clears, 1)
    }

    func testExplicitRemoteCleanupIsIdempotent() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.setupChainRemoteSubscription()
        fixture.interactor.clearChainRemoteSubscription(for: fixture.asset.chain.chainId)
        fixture.interactor.clearChainRemoteSubscription(for: fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.remote.detaches.count, 1)
    }

    func testNoSelectedChainDoesNotAttachRemoteData() throws {
        let fixture = try StakingMainFixture(hasAsset: false); fixture.interactor.setupChainRemoteSubscription()
        fixture.interactor.setupAccountRemoteSubscription()
        XCTAssertTrue(fixture.remote.attaches.isEmpty); XCTAssertTrue(fixture.updating.accounts.isEmpty)
    }

    func testAccountSubscriptionFailureDoesNotPreventSelectedAddress() throws {
        let fixture = try StakingMainFixture(); fixture.updating.failure = fixture.failure
        fixture.interactor.setupAccountRemoteSubscription(); fixture.interactor.provideSelectedAccount()
        XCTAssertEqual(fixture.output.addresses, [try fixture.address()])
    }

    func testActiveWalletReplacementPublishesItsOwnAddressAndBalanceSubscription() throws {
        let fixture = try StakingMainFixture(); let next = AccountGenerator.generateMetaAccount()
        fixture.select(next)
        XCTAssertEqual(fixture.output.wallets.map(\.metaId), [next.metaId])
        XCTAssertEqual(fixture.interactor.selectedAccount?.accountId, next.substrateAccountId)
        XCTAssertEqual(fixture.output.addresses.last, fixture.interactor.selectedAccount?.toAddress())
        XCTAssertEqual(fixture.balance.subscriptions.last, [fixture.asset])
        XCTAssertEqual(fixture.updating.accounts.last, next.substrateAccountId)
    }

    func testInactiveWalletChangeWaitsUntilScreenActivation() throws {
        let fixture = try StakingMainFixture(); let next = AccountGenerator.generateMetaAccount()
        fixture.interactor.changeActiveState(false); fixture.select(next)
        XCTAssertTrue(fixture.output.wallets.isEmpty)
        XCTAssertEqual(fixture.interactor.selectedAccount?.accountId, try fixture.account())
        fixture.interactor.changeActiveState(true)
        XCTAssertEqual(fixture.output.wallets.map(\.metaId), [next.metaId])
        XCTAssertEqual(fixture.interactor.selectedAccount?.accountId, next.substrateAccountId)
    }

    func testActivationWithUnchangedWalletDoesNotResetSubscriptions() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.changeActiveState(false)
        fixture.interactor.changeActiveState(true)
        XCTAssertEqual(fixture.updating.clears, 0); XCTAssertTrue(fixture.balance.subscriptions.isEmpty)
    }

    func testNetworkExpansionPreferencePersistsBothStates() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.saveNetworkInfoViewExpansion(isExpanded: true)
        XCTAssertTrue(fixture.preferences.stakingNetworkExpansion)
        fixture.interactor.saveNetworkInfoViewExpansion(isExpanded: false)
        XCTAssertFalse(fixture.preferences.stakingNetworkExpansion)
    }

    func testBalanceSubscriptionMissingWalletReportsSpecificError() throws {
        let fixture = try StakingMainFixture(hasWallet: false); fixture.interactor.performAccountInfoSubscription()
        XCTAssertEqual(fixture.output.errors.map { $0.0 }, ["balance"])
        XCTAssertTrue(fixture.output.errors.first?.1 is PersistentValueSettingsError)
        XCTAssertTrue(fixture.balance.subscriptions.isEmpty)
    }

    func testSavingSameAssetDoesNotReloadRemoteData() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.save(chainAsset: fixture.asset); fixture.flush()
        XCTAssertTrue(fixture.remote.attaches.isEmpty); XCTAssertTrue(fixture.services.chains.isEmpty)
    }

    func testRelayNominatorLimitsSubscribeToAllThreeCurrentChainValues() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.performNominatorLimitsSubscripion()
        XCTAssertEqual(fixture.local.requests.map(\.kind), ["MinimumBond", "NominatorCount", "MaximumNominators"])
        XCTAssertEqual(Set(fixture.local.requests.map(\.chain)), [fixture.asset.chain.chainId])
    }

    func testClearingNominatorLimitsRemovesEveryObserver() throws {
        let fixture = try StakingMainFixture(); fixture.interactor.performNominatorLimitsSubscripion()
        fixture.interactor.clearNominatorsLimitProviders()
        XCTAssertNil(fixture.local.minimumBond.observer); XCTAssertNil(fixture.local.nominatorCount.observer)
        XCTAssertNil(fixture.local.maximumNominators.observer)
    }
}
