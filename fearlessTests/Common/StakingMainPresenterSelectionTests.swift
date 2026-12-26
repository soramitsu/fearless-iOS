import SSFModels
import XCTest
@testable import fearless

final class StakingMainPresenterSelectionTests: XCTestCase {
    func testOrdinaryAssetSelectionPersistsChosenAssetWithoutSwitchingModule() {
        let fixture = StakingPresenterFixture()
        fixture.presenter.assetSelection(
            view: ChainSelectionViewProtocolStub(), didCompleteWith: fixture.asset,
            context: AssetSelectionStakingType.normal(chainAsset: fixture.asset)
        )
        XCTAssertEqual(fixture.interactor.saved, [fixture.asset])
        XCTAssertTrue(fixture.module.switches.isEmpty)
    }

    func testPoolAssetSelectionPersistsChosenAssetAndSwitchesModule() {
        let fixture = StakingPresenterFixture()
        let context = AssetSelectionStakingType.pool(chainAsset: fixture.asset)
        fixture.presenter.assetSelection(
            view: ChainSelectionViewProtocolStub(), didCompleteWith: fixture.asset, context: context
        )
        XCTAssertEqual(fixture.interactor.saved, [fixture.asset])
        XCTAssertEqual(fixture.module.switches, [context])
    }

    func testSelectionRejectsMissingOrMalformedContext() {
        let fixture = StakingPresenterFixture()
        for context: Any? in [nil, "invalid", AssetSelectionStakingType.normal(chainAsset: nil)] {
            fixture.presenter.assetSelection(
                view: ChainSelectionViewProtocolStub(), didCompleteWith: fixture.asset, context: context
            )
        }
        XCTAssertTrue(fixture.interactor.saved.isEmpty)
        XCTAssertTrue(fixture.module.switches.isEmpty)
    }

    func testRedeemRequiresAnAvailableController() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.performRedeemAction()
        XCTAssertTrue(fixture.router.routes.isEmpty)
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        fixture.presenter.performRedeemAction()
        XCTAssertEqual(fixture.router.routes.last?.kind, "redeem")
    }

    func testControllerFailureInvalidatesPreviouslyAvailableController() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        fixture.presenter.didReceiveControllerAccount(result: .failure(NSError(domain: "test", code: 1)))
        fixture.presenter.performRedeemAction()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testAddressReplacementInvalidatesPreviousController() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        fixture.presenter.didReceive(selectedAddress: "Bob")
        fixture.presenter.performRedeemAction()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testAssetReplacementInvalidatesPreviousController() {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.didReceiveControllerAccount(result: .success(fixture.validator.account()))
        fixture.presenter.didReceive(newChainAsset: SendPresenterFixture.chainAsset(
            chainId: "other", symbol: "OTR", precision: 2
        ))
        fixture.presenter.didReceive(selectedAddress: "Bob")
        fixture.presenter.performRedeemAction()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testNominationAndValidatorStatusActionsRequireResolvedRole() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        fixture.presenter.performNominationStatusAction()
        fixture.presenter.performValidationStatusAction()
        XCTAssertEqual(fixture.router.alertCount, 0)
        try fixture.bond()
        fixture.presenter.didReceive(eraStakersInfo: EraStakersInfo(activeEra: 10, validators: []))
        fixture.presenter.performNominationStatusAction()
        XCTAssertEqual(fixture.router.alertCount, 1)
        try fixture.bond(role: "validator")
        fixture.presenter.performValidationStatusAction()
        XCTAssertEqual(fixture.router.alertCount, 2)
    }
}
