@testable import fearless
import Foundation
import XCTest

@MainActor
final class RewardPayoutPresenterTests: XCTestCase {
    func testSetupStartsLoadingAndConnectsInteractorOnce() {
        let f = RewardPayoutContractFixture(); f.presenter.setup()
        XCTAssertEqual(f.input.setups, 1)
        XCTAssertEqual(f.input.reloads, 0)
        XCTAssertEqual(f.view.states.count, 1)
        guard case .loading(true) = f.view.states[0] else { return XCTFail("Initial load must be visible") }
    }

    func testExplicitRetryStartsLoadingAndRequestsOneReload() {
        let f = RewardPayoutContractFixture(); f.presenter.reload()
        XCTAssertEqual(f.input.reloads, 1)
        XCTAssertEqual(f.input.setups, 0)
        guard case .loading(true) = f.view.states.last else { return XCTFail("Retry must expose loading") }
    }

    func testSuccessfulPayoutSnapshotStopsLoadingAndRendersActualFactoryRows() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        XCTAssertEqual(f.view.states.count, 2)
        guard case .loading(false) = f.view.states[0], case let .payoutsList(model) = f.view.states[1] else { return XCTFail("Success must stop loading before rows") }
        XCTAssertEqual(model.value(for: Locale(identifier: "en_US")).cellViewModels.first?.tokenAmountText, "+1.250 DOT")
    }

    func testEmptySnapshotRendersEmptyStateAfterStoppingLoading() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([])))
        XCTAssertEqual(f.view.states.count, 2)
        guard case .loading(false) = f.view.states[0], case .emptyList = f.view.states[1] else { return XCTFail("No pending payouts must display empty state") }
    }

    func testFailureClearsPreviouslyAvailablePayoutRoutesAndDisplaysLocalizedError() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        f.presenter.didReceive(result: .failure(.unknown))
        guard case let .error(message) = f.view.states.last else { return XCTFail("Failed refresh must expose an error") }
        XCTAssertEqual(message.value(for: Locale(identifier: "ja")), R.string.localizable.commonErrorNoDataRetrieved(preferredLanguages: ["ja"]))
        f.presenter.handleSelectedHistory(at: 0); f.presenter.handlePayoutAction()
        XCTAssertTrue(f.route.details.isEmpty)
        XCTAssertTrue(f.route.confirmations.isEmpty)
        XCTAssertNil(f.presenter.getTimeLeftString(at: 0))
    }

    func testSuccessfulSnapshotAfterFailureRestoresCurrentRows() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .failure(.unknown))
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout(name: "Recovered")])))
        guard case let .payoutsList(model) = f.view.states.last else { return XCTFail("Successful retry must restore rows") }
        XCTAssertEqual(model.value(for: Locale(identifier: "en_US")).cellViewModels.map { $0.addressOrName }, ["Recovered"])
    }

    func testDetailSelectionCarriesExactPayoutEraDepthWalletAndOwner() throws {
        let f = RewardPayoutContractFixture()
        let first = RewardPayoutContractData.payout(), second = RewardPayoutContractData.payout(era: 12, reward: 7, name: "Second", byte: 0x73)
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([first, second], active: 15, depth: 84)))
        f.presenter.handleSelectedHistory(at: 1)
        let route = try XCTUnwrap(f.route.details.first)
        XCTAssertEqual(f.route.details.count, 1)
        XCTAssertEqual(route.payout.validator, second.validator)
        XCTAssertEqual(route.payout.era, 12)
        XCTAssertEqual(route.payout.reward, 7)
        XCTAssertEqual(route.activeEra, 15)
        XCTAssertEqual(route.depth, 84)
        XCTAssertEqual(route.wallet.metaId, f.wallet.metaId)
        XCTAssertEqual(route.asset.identifier, f.asset.identifier)
        XCTAssertTrue(route.owner === f.view)
    }

    func testInvalidDetailIndicesCannotRouteAnyPayout() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        f.presenter.handleSelectedHistory(at: -1); f.presenter.handleSelectedHistory(at: 1)
        XCTAssertTrue(f.route.details.isEmpty)
        f.presenter.handleSelectedHistory(at: 0)
        XCTAssertEqual(f.route.details.count, 1)
    }

    func testNoSnapshotCannotOpenDetailsOrPayoutConfirmation() {
        let f = RewardPayoutContractFixture()
        f.presenter.handleSelectedHistory(at: 0); f.presenter.handlePayoutAction()
        XCTAssertTrue(f.route.details.isEmpty && f.route.confirmations.isEmpty)
        XCTAssertNil(f.presenter.getTimeLeftString(at: 0))
    }

    func testPayoutConfirmationReceivesEveryCurrentPayoutInOrder() throws {
        let f = RewardPayoutContractFixture()
        let payouts = [RewardPayoutContractData.payout(era: 11), RewardPayoutContractData.payout(era: 9, name: "B")]
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info(payouts)))
        f.presenter.handlePayoutAction()
        let route = try XCTUnwrap(f.route.confirmations.first)
        XCTAssertEqual(f.route.confirmations.count, 1)
        XCTAssertEqual(route.payouts.map { $0.era }, [11, 9])
        XCTAssertEqual(route.wallet.metaId, f.wallet.metaId)
        XCTAssertEqual(route.asset.identifier, f.asset.identifier)
        XCTAssertTrue(route.owner === f.view)
    }

    func testEmptySnapshotCannotOpenAnEmptyPayoutConfirmation() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([])))
        f.presenter.handlePayoutAction()
        XCTAssertTrue(f.route.confirmations.isEmpty)
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        f.presenter.handlePayoutAction()
        XCTAssertEqual(f.route.confirmations.count, 1)
    }

    func testCountdownBeforePayoutSnapshotDoesNotRenderPrematureRows() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(eraCountdownResult: .success(RewardPayoutContractData.countdown()))
        XCTAssertTrue(f.view.states.isEmpty)
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        guard case let .payoutsList(resource) = f.view.states.last else { return XCTFail("Current payout must render") }
        XCTAssertNotNil(resource.value(for: Locale(identifier: "en_US")).eraComletionTime)
    }

    func testCountdownFailureRemovesTimerWithoutDiscardingCurrentRewards() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(eraCountdownResult: .success(RewardPayoutContractData.countdown()))
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        f.presenter.didReceive(eraCountdownResult: .failure(NSError(domain: "SyntheticCountdown", code: 1)))
        guard case let .payoutsList(resource) = f.view.states.last else { return XCTFail("Countdown failure must keep rewards") }
        let model = resource.value(for: Locale(identifier: "en_US"))
        XCTAssertNil(model.eraComletionTime)
        XCTAssertEqual(model.cellViewModels.count, 1)
        XCTAssertEqual(model.cellViewModels.first?.daysLeftText.string, "")
    }

    func testSecondRowCountdownUsesItsOwnPayoutEra() throws {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(eraCountdownResult: .success(RewardPayoutContractData.countdown()))
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout(era: 0), RewardPayoutContractData.payout(era: 10)])))
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(try XCTUnwrap(f.presenter.getTimeLeftString(at: 0)).value(for: locale).string, R.string.localizable.stakingPayoutExpired(preferredLanguages: ["en"]))
        XCTAssertEqual(try XCTUnwrap(f.presenter.getTimeLeftString(at: 1)).value(for: locale).string, R.string.localizable.commonTimeLeftFormat("countdown", preferredLanguages: ["en"]))
    }

    func testDetachedScreenCannotOpenRewardDetailsOrConfirmation() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        f.presenter.view = nil
        f.presenter.handleSelectedHistory(at: 0); f.presenter.handlePayoutAction()
        XCTAssertTrue(f.route.details.isEmpty)
        XCTAssertTrue(f.route.confirmations.isEmpty)
        f.presenter.view = f.view
        f.presenter.handleSelectedHistory(at: 0); f.presenter.handlePayoutAction()
        XCTAssertEqual(f.route.details.count, 1)
        XCTAssertEqual(f.route.confirmations.count, 1)
    }

    func testPresenterDoesNotKeepDetachedViewAlive() {
        let f = RewardPayoutContractFixture()
        weak var old: RewardPayoutViewProbe?
        autoreleasepool { let view = RewardPayoutViewProbe(); old = view; f.presenter.view = view }
        XCTAssertNil(old)
    }

    func testInvalidTimerRowsCannotReturnAResourceForAnotherReward() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        XCTAssertNil(f.presenter.getTimeLeftString(at: -1))
        XCTAssertNil(f.presenter.getTimeLeftString(at: 1))
        XCTAssertNotNil(f.presenter.getTimeLeftString(at: 0))
    }

    func testTimerRowFromRemovedSnapshotIsRejectedAndCurrentRowCanRecover() {
        let f = RewardPayoutContractFixture()
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout()])))
        XCTAssertNotNil(f.presenter.getTimeLeftString(at: 0))
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([])))
        XCTAssertNil(f.presenter.getTimeLeftString(at: 0))
        f.presenter.didReceive(result: .success(RewardPayoutContractData.info([RewardPayoutContractData.payout(name: "Current")])))
        XCTAssertNotNil(f.presenter.getTimeLeftString(at: 0))
    }
}
