import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class PoolInfoPresenterContractTests: XCTestCase {
    func testLoadConnectsTheInteractorToThisPresenter() throws {
        let f = try PoolInfoFixture()
        XCTAssertEqual(f.interactor.setups, 1)
        XCTAssertTrue(f.interactor.output === f.presenter)
    }

    func testAppearanceShowsLoadingUntilPoolAndValidatorsArrive() throws {
        let f = try PoolInfoFixture()
        f.presenter.willAppear(view: f.view)
        XCTAssertEqual(f.view.starts, 1)
        XCTAssertTrue(f.view.models.isEmpty)
        try f.ready()
        XCTAssertEqual(f.view.models.count, 1)
        XCTAssertEqual(f.view.stops, 1)
        f.presenter.willAppear(view: f.view)
        XCTAssertEqual(f.view.starts, 1)
    }

    func testPoolWithoutValidatorsRemainsLoading() throws {
        let f = try PoolInfoFixture()
        try f.presenter.didReceive(stakingPool: f.pool())
        XCTAssertTrue(f.view.models.isEmpty)
        XCTAssertEqual(f.view.stops, 0)
    }

    func testValidatorsBeforePoolProduceTheSameReview() throws {
        let f = try PoolInfoFixture()
        f.presenter.didReceiveValidators(validators: .empty())
        XCTAssertTrue(f.view.models.isEmpty)
        try f.presenter.didReceive(stakingPool: f.pool())
        XCTAssertEqual(f.view.models.last?.indexTitle, "17")
        XCTAssertEqual(f.view.models.last?.validatorsCountAttributedString?.string.trimmingCharacters(in: .whitespaces).prefix(1), "0")
    }

    func testReadyDependenciesBeforeLoadingAreDeliveredOnLoad() throws {
        let f = try PoolInfoFixture(load: false)
        try f.ready()
        XCTAssertTrue(f.view.models.isEmpty)
        f.presenter.didLoad(view: f.view)
        XCTAssertEqual(f.view.models.last?.name, "Example pool")
    }

    func testInitialStatusIsVisibleBeforeSubscriptionsComplete() throws {
        let f = try PoolInfoFixture(status: .active(era: 9))
        XCTAssertEqual(PoolInfoFixture.status(f.view.statuses.last ?? nil), "active:9")
    }

    func testModuleStatusChangeReplacesVisibleStatus() throws {
        let f = try PoolInfoFixture(status: .active(era: 9))
        f.presenter.didChange(status: .inactive(era: 10))
        XCTAssertEqual(PoolInfoFixture.status(f.view.statuses.last ?? nil), "inactive:10")
    }

    func testStashAddressUsesEightBytePalletAndLittleEndianPoolId() throws {
        let f = try PoolInfoFixture()
        try f.dependencies(poolId: "16909060", era: 25)
        let request = try XCTUnwrap(f.interactor.requests.last)
        let expected = Data("modlpy/nopls".utf8) + Data([0, 4, 3, 2, 1]) + Data(repeating: 0, count: 15)
        XCTAssertEqual(request.0, expected)
        XCTAssertEqual(request.1, 25)
    }

    func testMaximumUInt32PoolIdHasCanonicalAccountBytes() throws {
        let f = try PoolInfoFixture()
        try f.dependencies(poolId: "4294967295")
        let actual = try XCTUnwrap(f.interactor.requests.last).0
        XCTAssertEqual(actual, Data("modlpy/nopls".utf8) + Data([0, 255, 255, 255, 255]) + Data(repeating: 0, count: 15))
    }

    func testPoolIdOutsideRuntimeUInt32CannotRequestAnotherAccount() throws {
        let f = try PoolInfoFixture()
        try f.dependencies(poolId: "4294967296")
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testNonNumericPoolIdDoesNotRequestNomination() throws {
        let f = try PoolInfoFixture()
        try f.dependencies(poolId: "pool-17")
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testNegativePoolIdDoesNotRequestNomination() throws {
        let f = try PoolInfoFixture()
        try f.dependencies(poolId: "-1")
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testMalformedPalletIdCannotShiftPoolAccountBytes() throws {
        let f = try PoolInfoFixture()
        try f.dependencies(pallet: Data("short".utf8))
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testNoPalletMeansNoNominationRequest() throws {
        let f = try PoolInfoFixture()
        try f.presenter.didReceive(stakingPool: f.pool())
        f.presenter.didReceive(activeEra: .success(ActiveEraInfo(index: 7)))
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testPalletArrivingLastUnlocksNominationRequest() throws {
        let f = try PoolInfoFixture()
        try f.presenter.didReceive(stakingPool: f.pool())
        f.presenter.didReceive(activeEra: .success(ActiveEraInfo(index: 7)))
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        XCTAssertEqual(f.interactor.requests.count, 1)
        XCTAssertEqual(f.interactor.requests.last?.1, 7)
    }

    func testPoolArrivingLastUnlocksNominationRequest() throws {
        let f = try PoolInfoFixture()
        f.presenter.didReceive(activeEra: .success(ActiveEraInfo(index: 7)))
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        try f.presenter.didReceive(stakingPool: f.pool())
        XCTAssertEqual(f.interactor.requests.count, 1)
    }

    func testNilActiveEraDoesNotInventAnEra() throws {
        let f = try PoolInfoFixture()
        try f.presenter.didReceive(stakingPool: f.pool())
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        f.presenter.didReceive(activeEra: .success(nil))
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testFailedActiveEraDoesNotInventAnEra() throws {
        let f = try PoolInfoFixture()
        try f.presenter.didReceive(stakingPool: f.pool())
        f.presenter.didReceive(palletIdResult: .success(Data("py/nopls".utf8)))
        f.presenter.didReceive(activeEra: .failure(NSError(domain: "pool", code: 1)))
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testFailedPalletDoesNotRequestNomination() throws {
        let f = try PoolInfoFixture()
        try f.presenter.didReceive(stakingPool: f.pool())
        f.presenter.didReceive(activeEra: .success(ActiveEraInfo(index: 7)))
        f.presenter.didReceive(palletIdResult: .failure(NSError(domain: "pool", code: 2)))
        XCTAssertTrue(f.interactor.requests.isEmpty)
    }

    func testNewEraQueriesTheSameStashAtTheNewEra() throws {
        let f = try PoolInfoFixture()
        try f.dependencies()
        f.presenter.didReceive(activeEra: .success(ActiveEraInfo(index: 8)))
        XCTAssertEqual(f.interactor.requests.map { $0.1 }, [7, 8])
        XCTAssertEqual(f.interactor.requests.first?.0, f.interactor.requests.last?.0)
    }

    func testNominatorSelectionEditsOnlyNominatorAndRoutesCurrentPool() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        let selected = PoolInfoFixture.wallet(Data(repeating: 7, count: 32))
        f.presenter.selectedWallet(selected, for: 0)
        f.presenter.saveRolesDidTapped()
        let saved = try XCTUnwrap(f.router.updates.last)
        XCTAssertEqual(saved.0.nominator, selected.substrateAccountId)
        XCTAssertEqual(saved.0.root, f.wallet.substrateAccountId)
        XCTAssertEqual(saved.0.bouncer, Data(repeating: 3, count: 32))
        XCTAssertEqual(saved.1, "17")
        XCTAssertEqual(saved.2.chain.chainId, f.asset.chain.chainId)
        XCTAssertEqual(saved.3.metaId, f.wallet.metaId)
        XCTAssertEqual(f.view.models.last?.rolesChanged, true)
    }

    func testBouncerSelectionPreservesNominator() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)), for: 1)
        f.presenter.saveRolesDidTapped()
        let roles = try XCTUnwrap(f.router.updates.last).0
        XCTAssertEqual(roles.bouncer, Data(repeating: 7, count: 32))
        XCTAssertEqual(roles.nominator, Data(repeating: 2, count: 32))
    }

    func testRootSelectionRetainsAuthorityOfOriginalRootUntilConfirmed() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)), for: 2)
        f.presenter.saveRolesDidTapped()
        XCTAssertEqual(f.router.updates.last?.0.root, Data(repeating: 7, count: 32))
        XCTAssertEqual(f.view.models.last?.userIsRoot, true)
    }

    func testUnknownWalletContextCannotChangeRoles() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)), for: 99)
        XCTAssertEqual(f.view.models.last?.rolesChanged, false)
        f.presenter.saveRolesDidTapped()
        if let saved = f.router.updates.last {
            XCTAssertEqual(saved.0, try f.pool().info.roles)
        }
    }

    func testWalletMissingChainAccountCannotSilentlyDeleteNominatorRole() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(nil), for: 0)
        XCTAssertEqual(f.view.models.last?.rolesChanged, false)
        XCTAssertEqual(f.view.models.last?.nominatorName, try Data(repeating: 2, count: 32).toAddress(using: .substrate(42)))
    }

    func testSavingBeforePoolLoadsDoesNotRoute() throws {
        let f = try PoolInfoFixture()
        f.presenter.saveRolesDidTapped()
        XCTAssertTrue(f.router.updates.isEmpty)
    }

    func testPoolDisappearanceCannotSubmitStaleRoleEdits() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)), for: 0)
        f.presenter.didReceive(stakingPool: nil)
        f.presenter.saveRolesDidTapped()
        XCTAssertTrue(f.router.updates.isEmpty)
    }

    func testRolePickersHaveDistinctContextsAndTheCurrentDelegate() throws {
        let f = try PoolInfoFixture()
        f.presenter.nominatorDidTapped()
        f.presenter.bouncerDidTapped()
        f.presenter.rootDidTapped()
        XCTAssertEqual(f.router.selectors.map { $0.0 }, [0, 1, 2])
        XCTAssertTrue(f.router.selectors.allSatisfy { $0.1 === f.presenter })
    }

    func testValidatorNavigationKeepsChainAndWallet() throws {
        let f = try PoolInfoFixture()
        f.presenter.didTapValidators()
        XCTAssertEqual(f.router.validators.last?.0.chain.chainId, f.asset.chain.chainId)
        XCTAssertEqual(f.router.validators.last?.1.metaId, f.wallet.metaId)
    }

    func testCloseDismissesTheCurrentScreen() throws {
        let f = try PoolInfoFixture()
        f.presenter.didTapCloseButton()
        XCTAssertEqual(f.router.dismissals, 1)
    }

    func testCopyReportsOneStatusEvent() throws {
        let f = try PoolInfoFixture()
        f.presenter.copyAddressTapped()
        XCTAssertEqual(f.router.copied, 1)
    }

    func testLocalizationRebuildsTheVisibleReviewWithoutLosingEdits() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)), for: 0)
        let count = f.view.models.count
        f.presenter.applyLocalization()
        XCTAssertEqual(f.view.models.count, count + 1)
        XCTAssertEqual(f.view.models.last?.rolesChanged, true)
    }

    func testNominationAndEraUpdatesRefreshVisibleStatus() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.didReceive(eraStakersInfo: EraStakersInfo(activeEra: 7, validators: []))
        XCTAssertEqual(PoolInfoFixture.status(f.view.statuses.last ?? nil), "validatorsNotSelected")
        try f.presenter.didReceive(nomination: PoolMainModelFixture().nomination())
        XCTAssertEqual(PoolInfoFixture.status(f.view.statuses.last ?? nil), "active:7")
        f.presenter.didReceive(nomination: nil)
        XCTAssertEqual(PoolInfoFixture.status(f.view.statuses.last ?? nil), "validatorsNotSelected")
    }

    func testUnrelatedReadErrorCannotChangeDisplayedRoleEdits() throws {
        let f = try PoolInfoFixture()
        try f.ready()
        f.presenter.selectedWallet(PoolInfoFixture.wallet(Data(repeating: 7, count: 32)), for: 0)
        f.presenter.didReceive(error: NSError(domain: "pool", code: 3))
        XCTAssertEqual(f.view.models.last?.rolesChanged, true)
    }
}
