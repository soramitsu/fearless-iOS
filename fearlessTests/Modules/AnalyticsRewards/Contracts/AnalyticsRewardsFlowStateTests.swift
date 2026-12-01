import XCTest
@testable import fearless

final class AnalyticsRewardsFlowStateTests: XCTestCase {
    func testEachReceivedHistoryReplacesThePriorSnapshotAndPublishesOnce() throws {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); let output = AnalyticsRewardsFlowOutput(); f.state.setStateListener(output)
            f.receive([f.reward("old", amount: 100)]); f.receive([f.reward("current", amount: 250)])
            XCTAssertEqual(output.renders, 2)
            let model = try XCTUnwrap(f.model()); XCTAssertEqual(model.summaryViewModel.tokenAmount, f.amount(2.5))
            XCTAssertEqual(model.sections.flatMap(\.items).count, 1)
        }
    }

    func testRemovedHistoryClearsThePriorSnapshotAndPublishesAbsence() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); let output = AnalyticsRewardsFlowOutput(); f.state.setStateListener(output)
            f.receive([f.reward("old")]); f.receive(nil)
            XCTAssertNil(f.model()); XCTAssertEqual(output.renders, 2)
        }
    }

    func testOriginalErrorsReachTheCurrentListenerWithoutInventingHistory() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); let output = AnalyticsRewardsFlowOutput(); f.state.setStateListener(output)
            let error = NSError(domain: "Analytics reward transport", code: 73)
            f.receive(error: error)
            XCTAssertEqual(output.errors.count, 1); XCTAssertTrue((output.errors.first as NSError?) === error)
            XCTAssertEqual(output.renders, 0); XCTAssertNil(f.model())
        }
    }

    func testReplacingTheListenerStopsNotificationsToThePreviousOwner() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow); let old = AnalyticsRewardsFlowOutput(); let current = AnalyticsRewardsFlowOutput()
            f.state.setStateListener(old); f.receive([]); f.state.setStateListener(current); f.receive([])
            XCTAssertEqual(old.renders, 1); XCTAssertEqual(current.renders, 1)
            f.state.setStateListener(nil); f.receive([]); XCTAssertEqual(current.renders, 1)
        }
    }

    func testStatesDoNotRetainTheScreenListener() {
        for flow in AnalyticsRewardsFlowFixture.Flow.allCases {
            let f = AnalyticsRewardsFlowFixture(flow)
            var output: AnalyticsRewardsFlowOutput? = AnalyticsRewardsFlowOutput()
            weak var released = output; f.state.setStateListener(output); output = nil
            XCTAssertNil(released); XCTAssertNil(f.state.stateListener)
        }
    }

    func testParachainHistoryAddressComesFromItsActualWalletAndChain() {
        let f = AnalyticsRewardsFlowFixture(.parachain)
        XCTAssertEqual(f.state.historyAddress, f.wallet.fetch(for: f.chainAsset.chain.accountRequest())?.toAddress())
        XCTAssertFalse(f.state.hasPendingRewards)
    }
}
