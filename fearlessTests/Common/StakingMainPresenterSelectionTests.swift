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

    func testParachainMainAndManageActionsOfferTheSelectedDelegation() throws {
        let fixture = StakingPresenterFixture()
        let delegation = try delegation()
        fixture.presenter.performParachainMainAction(for: delegation)
        assertDelegationOptions(fixture.router.managedItems, delegation: delegation)
        fixture.presenter.performParachainManageStakingAction(for: delegation)
        assertDelegationOptions(fixture.router.managedItems, delegation: delegation)
    }

    func testParachainManagementPickerRoutesBalanceAndCollatorDetails() throws {
        let fixture = StakingPresenterFixture()
        fixture.select()
        let delegation = try delegation()
        fixture.presenter.performParachainManageStakingAction(for: delegation)
        fixture.presenter.modalPickerDidSelectModelAtIndex(0, context: fixture.router.managedContext)
        fixture.presenter.modalPickerDidSelectModelAtIndex(1, context: fixture.router.managedContext)
        XCTAssertEqual(fixture.router.routes.map(\.kind), ["balance", "validatorInfo"])
        XCTAssertTrue(fixture.router.routes.allSatisfy { $0.asset == fixture.asset })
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

    private func delegation() throws -> ParachainStakingDelegationInfo {
        let data = Data("""
        {"owner":"AQID","amount":"500"}
        """.utf8)
        return ParachainStakingDelegationInfo(
            delegation: try JSONDecoder().decode(ParachainStakingDelegation.self, from: data),
            collator: RewardEngineFixture.collator(RewardEngineFixture.first, apr: 4)
        )
    }

    private func assertDelegationOptions(
        _ options: [StakingManageOption], delegation: ParachainStakingDelegationInfo,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(options.count, 2, file: file, line: line)
        guard options.count == 2,
              case let .parachainStakingBalance(balance) = options[0],
              case let .yourCollator(collator) = options[1]
        else { return XCTFail("Wrong delegation options", file: file, line: line) }
        XCTAssertEqual(balance.delegation.amount, delegation.delegation.amount, file: file, line: line)
        XCTAssertEqual(collator.collator.owner, delegation.collator.owner, file: file, line: line)
    }
}
