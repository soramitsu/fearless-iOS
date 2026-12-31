import SSFModels
import XCTest
@testable import fearless

final class StakingPresenterOwnershipTests: XCTestCase {
    func testWalletChangePublishesItsOwnAddressBeforeInteractorAddressCallback() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        let next = AccountGenerator.generateMetaAccount()
        let address = try XCTUnwrap(next.fetch(for: fixture.asset.chain.accountRequest())?.toAddress())
        fixture.presenter.didReceive(selectedWallet: next)
        XCTAssertEqual(fixture.view.headers.last?.address, address)
        XCTAssertEqual(fixture.modelFactory.wallets.last?.metaId, next.metaId)
        XCTAssertEqual(fixture.modelFactory.balances.last, 0)
    }

    func testSameWalletNotificationPreservesBalanceAndController() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        fixture.presenter.didReceive(selectedWallet: fixture.wallet)
        XCTAssertEqual(fixture.view.headers.last?.address, "Alice")
        XCTAssertEqual(fixture.modelFactory.balances.last, 10)
        fixture.presenter.performRedeemAction()
        XCTAssertEqual(fixture.router.routes.last?.kind, "redeem")
    }

    func testSameWalletCurrencyChangePreservesAccountState() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        let updated = fixture.wallet.replacingCurrency(.euro()).replacingName("Updated wallet")
        fixture.presenter.didReceive(selectedWallet: updated)
        XCTAssertEqual(fixture.modelFactory.balances.last, 10)
        XCTAssertEqual(fixture.view.headers.last?.address, "Alice")
    }

    func testDeferredMainActionContinuesOnceForUnchangedContext() throws {
        let (fixture, validator) = deferredFixture()
        fixture.presenter.performMainAction()
        let continuation = try XCTUnwrap(validator.delegates.last)
        XCTAssertTrue(fixture.router.routes.isEmpty)
        continuation.didCompleteWarningHandling()
        continuation.didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["setup"])
        XCTAssertEqual(fixture.router.routes.first?.wallet.metaId, fixture.wallet.metaId)
    }

    func testDeferredMainActionRejectsChangedWallet() throws {
        let (fixture, validator) = deferredFixture()
        fixture.presenter.performMainAction()
        fixture.presenter.didReceive(selectedWallet: AccountGenerator.generateMetaAccount())
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDeferredMainActionRejectsWalletRoundTrip() throws {
        let (fixture, validator) = deferredFixture()
        fixture.presenter.performMainAction()
        fixture.presenter.didReceive(selectedWallet: AccountGenerator.generateMetaAccount())
        fixture.presenter.didReceive(selectedWallet: fixture.wallet)
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDeferredMainActionRejectsChangedAsset() throws {
        let (fixture, validator) = deferredFixture()
        fixture.presenter.performMainAction()
        fixture.presenter.didReceive(newChainAsset: SendPresenterFixture.chainAsset(
            chainId: "new",
            symbol: "NEW",
            precision: 4
        ))
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDeferredMainActionRejectsChangedAddress() throws {
        let (fixture, validator) = deferredFixture()
        fixture.presenter.performMainAction()
        fixture.presenter.didReceive(selectedAddress: "Bob")
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDeferredMainActionKeepsSameWalletMetadataUpdate() throws {
        let (fixture, validator) = deferredFixture()
        fixture.presenter.performMainAction()
        fixture.presenter.didReceive(selectedWallet: fixture.wallet)
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }

    func testDeferredValidatorSetupKeepsUnchangedBondContext() throws {
        let (fixture, validator) = try bondedFixture()
        fixture.presenter.performSetupValidatorsForBondedAction()
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertEqual(fixture.router.routes.last?.kind, "setupValidators")
        XCTAssertEqual(fixture.router.routes.last?.wallet.metaId, fixture.wallet.metaId)
    }

    func testDeferredValidatorSetupRejectsNewWalletEvenWhenControllerMatches() throws {
        let (fixture, validator) = try bondedFixture()
        fixture.presenter.performSetupValidatorsForBondedAction()
        fixture.presenter.didReceive(selectedWallet: AccountGenerator.generateMetaAccount())
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDeferredValidatorSetupRejectsWalletRoundTrip() throws {
        let (fixture, validator) = try bondedFixture()
        fixture.presenter.performSetupValidatorsForBondedAction()
        fixture.presenter.didReceive(selectedWallet: AccountGenerator.generateMetaAccount())
        fixture.presenter.didReceive(selectedWallet: fixture.wallet)
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testDeferredValidatorSetupRejectsAssetRoundTrip() throws {
        let (fixture, validator) = try bondedFixture()
        fixture.presenter.performSetupValidatorsForBondedAction()
        fixture.presenter.didReceive(newChainAsset: SendPresenterFixture.chainAsset(
            chainId: "new",
            symbol: "NEW",
            precision: 4
        ))
        fixture.presenter.didReceive(newChainAsset: fixture.asset)
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        try XCTUnwrap(validator.delegates.last).didCompleteWarningHandling()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testWalletWithoutCurrentChainAccountDoesNotPublishMixedAddress() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.loadBalance()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(fixture.wallet)
        ) as? [String: Any])
        object["metaId"] = "ethereum-only-wallet"
        object.removeValue(forKey: "substrateAccountId")
        object.removeValue(forKey: "substratePublicKey")
        let next = try JSONDecoder().decode(MetaAccountModel.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(next.fetch(for: fixture.asset.chain.accountRequest()))
        let previousHeaderCount = fixture.view.headers.count
        fixture.presenter.didReceive(selectedWallet: next)
        XCTAssertEqual(fixture.view.headers.count, previousHeaderCount)
        XCTAssertFalse(fixture.modelFactory.wallets.contains { $0.metaId == next.metaId })
    }

    private func deferredFixture() -> (StakingPresenterFixture, StakingDeferredValidatorFactory) {
        let validator = StakingDeferredValidatorFactory()
        let fixture = StakingPresenterFixture(dataValidatingFactory: validator)
        fixture.select()
        return (fixture, validator)
    }

    private func bondedFixture() throws -> (StakingPresenterFixture, StakingDeferredValidatorFactory) {
        let (fixture, validator) = deferredFixture()
        try fixture.bond()
        fixture.presenter.didReceive(payee: .controller)
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        return (fixture, validator)
    }
}
