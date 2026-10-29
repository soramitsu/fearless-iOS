import Foundation
import XCTest
@testable import fearless

final class RewardDestModelTests: XCTestCase {
    func testAllSupportedPayeeKindsResolveToTheirUserVisibleDestination() throws {
        let fixture = RewardDestSetupFixture(); let stash = try fixture.stash()
        let external = try fixture.account(fixture.otherWallet)
        let cases: [(RewardDestinationArg, RewardDestination<String>)] = [
            (.staked, .restake), (.stash, .payout(account: stash.stash)),
            (.controller, .payout(account: stash.controller)),
            (.account(external.accountId), .payout(account: try XCTUnwrap(external.toAddress()))),
            (.address("external-address"), .payout(account: "external-address"))
        ]
        for (payee, expected) in cases {
            XCTAssertEqual(
                try RewardDestination(
                    payee: payee,
                    stashItem: stash,
                    chainFormat: fixture.asset.chain.chainFormat
                ),
                expected
            )
        }
    }

    func testFactoryDisablesApplyForMissingOrIdenticalSelectionAndEnablesChangedSelection() throws {
        let fixture = RewardDestSetupFixture(); let output = RewardDestModelOutput()
        let factory = ChangeRewardDestinationViewModelFactory(rewardDestinationViewModelFactory: output)
        let choices: [(RewardDestination<fearless.ChainAccountResponse>?, Bool)] = [
            (nil, false), (.restake, false), (.payout(account: try fixture.account()), true)
        ]
        for (choice, expected) in choices {
            let model = factory.createViewModel(
                from: .restake,
                selectedRewardDestination: choice,
                bondedAmount: 10,
                calculator: fixture.engine,
                nomination: nil,
                priceData: nil
            )
            XCTAssertEqual(try XCTUnwrap(model).canApply, expected)
        }
    }

    func testSamePayoutAddressInAStoredWalletIsAlreadyApplied() throws {
        let fixture = RewardDestSetupFixture(); let account = try fixture.account()
        let output = RewardDestModelOutput()
        let factory = ChangeRewardDestinationViewModelFactory(rewardDestinationViewModelFactory: output)
        let model = factory.createViewModel(
            from: .payout(account: try XCTUnwrap(account.toAddress())),
            selectedRewardDestination: .payout(account: account),
            bondedAmount: 10,
            calculator: fixture.engine,
            nomination: nil,
            priceData: nil
        )
        XCTAssertFalse(try XCTUnwrap(model).canApply)
        XCTAssertEqual(output.addresses, [try XCTUnwrap(account.toAddress())])
        XCTAssertEqual(output.titles, [account.name])
    }

    func testHighestAvailableNomineeDeterminesRewardAndUnavailableNomineesAreIgnored() throws {
        let output = RewardDestModelOutput(); let engine = RewardDestModelCalculator()
        let factory = ChangeRewardDestinationViewModelFactory(rewardDestinationViewModelFactory: output)
        let missing = Data(repeating: 9, count: 32); engine.unavailable.insert(missing)
        let nomination = try makeNomination([RewardEngineFixture.first, missing, RewardEngineFixture.second])
        let model = factory.createViewModel(
            from: .restake,
            selectedRewardDestination: nil,
            bondedAmount: 100,
            calculator: engine,
            nomination: nomination,
            priceData: nil
        )
        XCTAssertNotNil(model)
        XCTAssertEqual(engine.bondedValidators, [RewardEngineFixture.second, RewardEngineFixture.second])
        XCTAssertTrue(engine.maxRequests.isEmpty)
        XCTAssertEqual(try XCTUnwrap(output.rewards.last ?? nil).restakeReturn, 80)
        XCTAssertEqual(try XCTUnwrap(output.rewards.last ?? nil).payoutReturn, 60)
    }

    func testNoEligibleNomineeFallsBackToNetworkMaximum() throws {
        let output = RewardDestModelOutput(); let engine = RewardDestModelCalculator()
        let factory = ChangeRewardDestinationViewModelFactory(rewardDestinationViewModelFactory: output)
        engine.unavailable.insert(RewardEngineFixture.first)
        let model = factory.createViewModel(
            from: .restake,
            selectedRewardDestination: nil,
            bondedAmount: 100,
            calculator: engine,
            nomination: try makeNomination([RewardEngineFixture.first]),
            priceData: nil
        )
        XCTAssertNotNil(model); XCTAssertTrue(engine.bondedValidators.isEmpty)
        XCTAssertEqual(engine.maxRequests, [true, false])
    }

    func testCalculatorFailureDoesNotPublishAUsableRewardSelection() throws {
        let output = RewardDestModelOutput(); let engine = RewardDestModelCalculator(); engine.failBonded = true
        let factory = ChangeRewardDestinationViewModelFactory(rewardDestinationViewModelFactory: output)
        let model = factory.createViewModel(
            from: .restake,
            selectedRewardDestination: nil,
            bondedAmount: 100,
            calculator: engine,
            nomination: try makeNomination([RewardEngineFixture.first]),
            priceData: nil
        )
        XCTAssertNil(model); XCTAssertTrue(output.rewards.isEmpty)
    }

    func testPayoutRenderingFailureDoesNotEnableApply() throws {
        let fixture = RewardDestSetupFixture(); let output = RewardDestModelOutput(); output.failPayout = true
        let factory = ChangeRewardDestinationViewModelFactory(rewardDestinationViewModelFactory: output)
        let model = factory.createViewModel(
            from: .restake,
            selectedRewardDestination: .payout(account: try fixture.account()),
            bondedAmount: 100,
            calculator: fixture.engine,
            nomination: nil,
            priceData: nil
        )
        XCTAssertNil(model); XCTAssertTrue(output.addresses.isEmpty)
    }

    private func makeNomination(_ targets: [Data]) throws -> Nomination {
        try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: [
            "targets": targets.map { $0.base64EncodedString() }, "submittedIn": "2"
        ]))
    }
}
