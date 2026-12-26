import BigInt
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class PoolDepositorConsumerTests: XCTestCase {
    func testSelectedRootIsSeparateFromOriginalDepositorInTheConfirmationPayload() throws {
        let setup = try PoolCreateContractFixture()
        try setup.ready()
        let root = PoolCreateContractFixture.wallet("new-root", byte: 8)
        setup.presenter.selectedWallet(root, for: 2)
        setup.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        setup.presenter.createDidTapped()
        let data = try XCTUnwrap(setup.router.confirmations.last)
        XCTAssertEqual(data.root.metaId, root.metaId)
        XCTAssertEqual(data.depositor.metaId, setup.wallet.metaId)
        XCTAssertEqual(data.depositor.substrateAccountId, setup.wallet.substrateAccountId)
        XCTAssertEqual(data.amount, 10)
    }

    func testEachRoleChangeClearsTheOldFeeAndCannotProceedUntilAReplacementArrives() throws {
        for role in 0 ... 2 {
            let setup = try PoolCreateContractFixture()
            try setup.ready()
            let requests = setup.input.estimates.count
            let selected = PoolCreateContractFixture.wallet("role-\(role)", byte: UInt8(role + 5))
            setup.presenter.selectedWallet(selected, for: role)
            XCTAssertNil(setup.view.latestFee)
            XCTAssertEqual(setup.input.estimates.count, requests + 1)
            XCTAssertEqual(setup.input.estimates.last?.roles?.depositor, setup.wallet.substrateAccountId)
            setup.presenter.createDidTapped()
            XCTAssertTrue(setup.router.confirmations.isEmpty)
            setup.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
            setup.presenter.createDidTapped()
            XCTAssertEqual(setup.router.confirmations.count, 1)
        }
    }

    func testRoleChangesEstimateTheActualDistinctAccountIds() throws {
        let setup = try PoolCreateContractFixture()
        try setup.ready()
        let nominator = PoolCreateContractFixture.wallet("nom", byte: 2)
        let bouncer = PoolCreateContractFixture.wallet("bounce", byte: 3)
        let root = PoolCreateContractFixture.wallet("root", byte: 4)
        setup.presenter.selectedWallet(nominator, for: 0)
        setup.presenter.selectedWallet(bouncer, for: 1)
        setup.presenter.selectedWallet(root, for: 2)
        let roles = try XCTUnwrap(setup.input.estimates.last?.roles)
        XCTAssertEqual(roles.depositor, setup.wallet.substrateAccountId)
        XCTAssertEqual(roles.root, root.substrateAccountId)
        XCTAssertEqual(roles.nominator, nominator.substrateAccountId)
        XCTAssertEqual(roles.bouncer, bouncer.substrateAccountId)
    }

    func testInvalidRoleContextLeavesTheCurrentFeeAndValidConfirmationIntact() throws {
        let setup = try PoolCreateContractFixture()
        try setup.ready()
        let requests = setup.input.estimates.count
        setup.presenter.selectedWallet(PoolCreateContractFixture.wallet("ignored", byte: 9), for: -1)
        XCTAssertEqual(setup.input.estimates.count, requests)
        XCTAssertNotNil(setup.view.latestFee)
        setup.presenter.createDidTapped()
        XCTAssertEqual(setup.router.confirmations.last?.depositor.metaId, setup.wallet.metaId)
        XCTAssertEqual(setup.router.confirmations.last?.root.metaId, setup.wallet.metaId)
    }

    func testDisplayedRootAndRolesUseSelectionsWhileCurrencyRemainsTheDepositors() throws {
        let roles = try PoolDepositorFixture()
        defer { roles.drain() }
        let data = roles.data(root: roles.root.replacingCurrency(.euro()))
        let fixture = try PoolCreateConfirmContractFixture(createData: data, funding: roles.depositor)
        let model = try XCTUnwrap(fixture.view.models.last)
        XCTAssertEqual(model.rootName, roles.root.name)
        XCTAssertEqual(model.nominatorName, roles.nominator.name)
        XCTAssertEqual(model.bouncerName, roles.bouncer.name)
        XCTAssertEqual(fixture.factory.inputs.last?.currency, roles.depositor.selectedCurrency)
        XCTAssertNotEqual(data.root.selectedCurrency, roles.depositor.selectedCurrency)
        XCTAssertEqual(fixture.input.estimates, 1)
        XCTAssertTrue(fixture.input.output === fixture.presenter)
    }

    func testSuccessfulCreationKeepsDepositorPayoutAndRoutesNominationToSelectedNominator() throws {
        let roles = try PoolDepositorFixture()
        defer { roles.drain() }
        let fixture = try PoolCreateConfirmContractFixture(createData: roles.data(), funding: roles.depositor)
        fixture.authorizer.allow = false
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.input.submissions, 0)
        fixture.authorizer.allow = true
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.authorizer.requests, 2)
        XCTAssertEqual(fixture.input.submissions, 1)
        fixture.presenter.didReceive(extrinsicResult: .success("created-hash"))
        XCTAssertTrue(fixture.router.completions.isEmpty)
        try fixture.presenter.didReceive(stakingPoolMembers: .success(fixture.member()))
        XCTAssertEqual(fixture.router.completions.count, 1)
        XCTAssertEqual(fixture.router.completions.last?.0, "created-hash")
        XCTAssertTrue(fixture.router.routes.isEmpty)
        try XCTUnwrap(fixture.router.completions.last?.1)()
        let route = try XCTUnwrap(fixture.router.routes.last)
        XCTAssertEqual(route.poolId, 18)
        XCTAssertEqual(route.state.amount, 10)
        XCTAssertEqual(route.state.rewardDestination.payoutAccount?.accountId, roles.depositor.substrateAccountId)
        XCTAssertEqual(route.wallet.metaId, roles.nominator.metaId)
        XCTAssertNotEqual(route.wallet.metaId, roles.depositor.metaId)
    }

    func testFailedSubmissionAndNilMembershipDoNotRouteAnyWallet() throws {
        let roles = try PoolDepositorFixture()
        defer { roles.drain() }
        let fixture = try PoolCreateConfirmContractFixture(createData: roles.data(), funding: roles.depositor)
        fixture.presenter.didReceive(extrinsicResult: .failure(URLError(.notConnectedToInternet)))
        fixture.presenter.didReceive(stakingPoolMembers: .success(nil))
        XCTAssertEqual(fixture.router.errors.count, 1)
        XCTAssertTrue(fixture.router.completions.isEmpty)
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }
}
