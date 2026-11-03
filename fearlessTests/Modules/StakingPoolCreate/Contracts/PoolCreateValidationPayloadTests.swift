import BigInt
import XCTest
@testable import fearless

@MainActor
final class PoolCreateValidationPayloadTests: XCTestCase {
    func testValidCreationPreservesNameAmountAssetAndNextPoolIdentity() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        let data = try XCTUnwrap(fixture.router.confirmations.last)
        XCTAssertEqual(data.poolId, 18)
        XCTAssertEqual(data.poolName, "Pool name")
        XCTAssertEqual(data.amount, 10)
        XCTAssertEqual(data.root.metaId, fixture.wallet.metaId)
        XCTAssertEqual(data.chainAsset.chain.chainId, fixture.asset.chain.chainId)
        XCTAssertEqual(data.chainAsset.asset.id, fixture.asset.asset.id)
    }

    func testChosenRootInTheDisplayedModelIsAlsoTheConfirmationRoot() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        let selected = PoolCreateContractFixture.wallet("selected-root", byte: 9)
        fixture.presenter.selectedWallet(selected, for: 2)
        XCTAssertEqual(fixture.view.models.last?.root, selected.name)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.last?.root.metaId, selected.metaId)
    }

    func testChosenNominatorAndBouncerReachConfirmationIndependently() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        let nominator = PoolCreateContractFixture.wallet("nom", byte: 2)
        let bouncer = PoolCreateContractFixture.wallet("bounce", byte: 3)
        fixture.presenter.selectedWallet(nominator, for: 0)
        fixture.presenter.selectedWallet(bouncer, for: 1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.createDidTapped()
        let data = try XCTUnwrap(fixture.router.confirmations.last)
        XCTAssertEqual(data.nominator.metaId, nominator.metaId)
        XCTAssertEqual(data.bouncer.metaId, bouncer.metaId)
        XCTAssertEqual(data.root.metaId, fixture.wallet.metaId)
    }

    func testUnknownLastPoolIdBlocksUntilARealZeroIdentityArrives() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.didReceiveLastPoolId(nil)
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        fixture.presenter.didReceiveLastPoolId(0)
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.last?.poolId, 1)
    }

    func testAmountBelowMinimumBondBlocksWhileExactMinimumPasses() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(amount: 4)
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertFalse(fixture.validators.presenter.messages.isEmpty)
        fixture.presenter.updateAmount(5)
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.last?.amount, 5)
    }

    func testMissingFeeRequestsAnotherEstimateAndRecoveryAllowsConfirmation() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(fee: nil)
        let requests = fixture.input.estimates.count
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.input.estimates.count, requests + 1)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 1000)
        XCTAssertEqual(fixture.input.estimates.last?.name, "Pool name")
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testFeeAndAmountCannotSpendMoreThanTheAvailableBalance() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(amount: 100)
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertFalse(fixture.validators.presenter.messages.isEmpty)
        fixture.presenter.updateAmount(98)
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.last?.amount, 98)
    }

    func testMissingPoolNameBlocksAndNewNameIsUsedByEstimateAndConfirmation() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        try fixture.name("")
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        try fixture.name("Replacement")
        XCTAssertEqual(fixture.input.estimates.last?.name, "Replacement")
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.last?.poolName, "Replacement")
    }

    func testExistentialDepositWarningRequiresAcknowledgementBeforeConfirmation() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(amount: 99)
        fixture.presenter.didReceive(existentialDepositResult: .success(200))
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.validators.presenter.actions.count, 1)
        try XCTUnwrap(fixture.validators.presenter.actions.first?.handler)()
        XCTAssertEqual(fixture.router.confirmations.last?.amount, 99)
        XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testFailedFeeRefreshCannotAuthorizeCreationWithAnOldEstimate() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure))
        let requests = fixture.input.estimates.count
        fixture.presenter.createDidTapped()
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertEqual(fixture.input.estimates.count, requests + 1)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.createDidTapped()
        XCTAssertEqual(fixture.router.confirmations.count, 1)
        XCTAssertEqual(fixture.router.confirmations.last?.amount, 10)
    }
}
