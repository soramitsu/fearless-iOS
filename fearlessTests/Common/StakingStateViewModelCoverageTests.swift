import BigInt
import IrohaCrypto
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class StakingStateViewModelCoverageTests: XCTestCase {
    func testMissingChainReturnsUndefinedAfterPreviouslyLoadedState() throws {
        let fixture = try StakingViewFixture()
        let factory = fixture.factory()
        let loaded = NoStashState(stateMachine: fixture.machine, commonData: fixture.common)
        guard case .noStash = factory.createViewModel(from: loaded) else { return XCTFail("Expected estimation") }
        let missing = NoStashState(stateMachine: fixture.machine, commonData: .empty)
        guard case .undefined = factory.createViewModel(from: missing) else { return XCTFail("Stale estimation") }
    }

    func testPendingStatesNeverReusePreviouslyLoadedBalance() throws {
        let fixture = try StakingViewFixture()
        let factory = fixture.factory()
        let states: [StakingStateProtocol] = [
            InitialRelaychainStakingState(stateMachine: fixture.machine, commonData: fixture.common),
            StashState(
                stateMachine: fixture.machine,
                commonData: fixture.common,
                stashItem: fixture.stash,
                ledgerInfo: nil,
                totalReward: nil
            ),
            PendingBondedState(
                stateMachine: fixture.machine,
                commonData: fixture.common,
                stashItem: fixture.stash,
                totalReward: nil,
                payee: nil
            ),
            PendingNominatorState(
                stateMachine: fixture.machine,
                commonData: fixture.common,
                stashItem: fixture.stash,
                ledgerInfo: nil,
                nomination: nil,
                totalReward: nil,
                payee: nil
            ),
            PendingValidatorState(
                stateMachine: fixture.machine,
                commonData: fixture.common,
                stashItem: fixture.stash,
                ledgerInfo: nil,
                prefs: nil,
                totalReward: nil,
                payee: nil
            )
        ]
        for state in states {
            _ = factory.createViewModel(from: fixture.bonded())
            guard case .undefined = factory.createViewModel(from: state) else { return XCTFail("Stale balance") }
        }
    }

    func testNoStashEstimationKeepsEnteredAmountAndAssetPrecisionWithoutRewards() throws {
        let fixture = try StakingViewFixture()
        let state = NoStashState(
            stateMachine: fixture.machine,
            commonData: fixture.common,
            rewardEstimationAmount: 12.5
        )
        guard case let .noStash(model, alerts) = fixture.factory().createViewModel(from: state) else {
            return XCTFail("Expected no stash")
        }
        XCTAssertEqual(model.amount, 12.5)
        XCTAssertEqual(model.assetInfo.assetPrecision, 2)
        XCTAssertNil(model.rewardViewModel)
        XCTAssertTrue(alerts.isEmpty)
        XCTAssertFalse(try XCTUnwrap(model.assetBalance.value(for: Locale(identifier: "en")).balance).isEmpty)
    }

    func testBondedBalanceUsesAssetPrecisionAndPromptsToChooseValidators() throws {
        let fixture = try StakingViewFixture()
        guard case let .nominator(resource, alerts, analytics) = fixture.factory()
            .createViewModel(from: fixture.bonded()) else {
            return XCTFail("Expected bonded view")
        }
        let model = resource.value(for: Locale(identifier: "en"))
        XCTAssertTrue(model.totalStakedAmount.contains("5"))
        XCTAssertFalse(model.hasPrice)
        XCTAssertEqual(model.totalStakedPrice, "")
        XCTAssertNil(analytics)
        XCTAssertEqual(alerts.count, 1)
        guard case .bondedSetValidators = alerts[0] else { return XCTFail("Expected selection prompt") }
    }

    func testBondedMinimumStakeAlertUsesStrictLessThanBoundary() throws {
        for minimum in [499, 500, 501] {
            let fixture = try StakingViewFixture()
            let state = fixture.bonded(common: fixture.common.byReplacing(minStake: BigUInt(minimum)))
            let alerts = fixture.factory().stakingAlertsForBondedState(state)
            XCTAssertEqual(
                alerts.contains {
                    if case .nominatorLowStake = $0 {
                        return true
                    }; return false
                },
                minimum > 500
            )
        }
    }

    func testNominatorWaitsForSubmittedEraThenBecomesInactive() throws {
        let fixture = try StakingViewFixture()
        for era: UInt32 in [9, 10, 11] {
            let common = fixture.common.byReplacing(eraStakersInfo: EraStakersInfo(activeEra: era, validators: []))
            let state = fixture.nominator(common: common)
            if era <= 10 {
                guard case let .waiting(_, nominationEra) = state.status else { return XCTFail("Expected waiting") }
                XCTAssertEqual(nominationEra, 10)
                XCTAssertNotNil(state.createStatusPresentableViewModel(locale: Locale(identifier: "en")))
            } else {
                guard case .inactive(era: 11) = state.status else { return XCTFail("Expected inactive") }
            }
        }
    }

    func testActiveNominatorMustFitRewardedValidatorCapacity() throws {
        let fixture = try StakingViewFixture()
        let others = try fixture.exposures([Data(repeating: 7, count: 32), fixture.accountId])
        let validator = EraValidatorInfo(
            accountId: Data(repeating: 8, count: 32),
            exposure: ValidatorExposure(total: 1000, own: 0, others: others),
            prefs: fixture.prefs
        )
        for capacity: UInt32 in [1, 2] {
            let common = fixture.common.byReplacing(eraStakersInfo: EraStakersInfo(
                activeEra: 11,
                validators: [validator]
            ))
            .byReplacing(maxNominatorsPerValidator: capacity)
            let state = fixture.nominator(common: common)
            XCTAssertEqual(state.allValidatorsWithoutReward, capacity == 1)
            if capacity == 1 {
                guard case .inactive = state.status else { return XCTFail("Outside reward capacity") }
            } else {
                guard case .active(era: 11) = state.status else { return XCTFail("Within reward capacity") }
            }
        }
    }

    func testNominatorInactiveAlertsDistinguishLowStakeAndNoSelectedValidators() throws {
        let fixture = try StakingViewFixture()
        for minimum in [500, 501] {
            let common = fixture.common.byReplacing(eraStakersInfo: EraStakersInfo(activeEra: 11, validators: []))
                .byReplacing(minStake: BigUInt(minimum))
            let state = fixture.nominator(common: common)
            let alerts = fixture.factory().stakingAlertsForNominatorState(state)
            XCTAssertEqual(alerts.count, 1)
            if minimum > 500 {
                guard case .nominatorLowStake = alerts[0] else { return XCTFail("Expected low stake") }
            } else {
                guard case .nominatorChangeValidators = alerts[0] else { return XCTFail("Expected validator advice") }
            }
            XCTAssertNotNil(state.createStatusPresentableViewModel(locale: Locale(identifier: "ja")))
        }
    }

    func testValidatorStatusMatchesItsOwnAccountAndCurrentEra() throws {
        let fixture = try StakingViewFixture()
        for active in [false, true] {
            let validator = EraValidatorInfo(
                accountId: active ? fixture.accountId : Data(repeating: 7, count: 32),
                exposure: ValidatorExposure(total: 1000, own: 1000, others: []),
                prefs: fixture.prefs
            )
            let common = fixture.common.byReplacing(eraStakersInfo: EraStakersInfo(
                activeEra: 11,
                validators: [validator]
            ))
            let state = fixture.validator(common: common)
            if active {
                guard case .active(era: 11) = state.status else { return XCTFail("Expected active") }
            } else {
                guard case .inactive(era: 11) = state.status else { return XCTFail("Expected inactive") }
            }
            XCTAssertNotNil(state.createStatusPresentableViewModel(for: Locale(identifier: "en")))
            guard case let .validator(model, _, _) = fixture.factory().createViewModel(from: state) else {
                return XCTFail("Expected validator view")
            }
            XCTAssertFalse(model.value(for: Locale(identifier: "en")).totalStakedAmount.isEmpty)
        }
    }

    func testInvalidAccountStatusesFailClosedWithoutCrashing() throws {
        let fixture = try StakingViewFixture()
        let common = fixture.common.byReplacing(eraStakersInfo: EraStakersInfo(activeEra: 11, validators: []))
        let invalid = StashItem(stash: "invalid", controller: "invalid")
        let nominator = fixture.nominator(common: common, stash: invalid)
        let validator = fixture.validator(common: common, stash: invalid)
        guard case .undefined = nominator.status else { return XCTFail("Invalid nominator") }
        guard case .undefined = validator.status else { return XCTFail("Invalid validator") }
        XCTAssertFalse(nominator.allValidatorsWithoutReward)
        XCTAssertNil(nominator.createStatusPresentableViewModel(locale: nil))
        XCTAssertNil(validator.createStatusPresentableViewModel(for: nil))
    }

    func testParachainNoDelegationsStillShowsEstimationWithoutInventedRows() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        guard case let .delegations(_, rows, alerts, _) = fixture.factory().createViewModel(from: state) else {
            return XCTFail("Expected delegation view")
        }
        XCTAssertNil(rows)
        XCTAssertTrue(alerts.isEmpty)
    }

    func testParachainMissingPriceIsNotAdvertisedAsAvailable() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        try state.process(delegationInfos: [fixture.delegation(address: "A")])
        let rows = try fixture.rows(state)
        XCTAssertFalse(try XCTUnwrap(rows.first).hasPrice)
        XCTAssertEqual(rows.first?.totalStakedPrice, "")
    }

    func testParachainRedeemRequestOnlyMarksMatchingCollatorReady() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        try state.process(delegationInfos: [fixture.delegation(address: "A"), fixture.delegation(address: "B")])
        try state.process(roundInfo: fixture.round(first: 100, length: 100))
        try state.process(scheduledRequests: ["A": [fixture.request()]])
        let rows = try fixture.rows(state)
        XCTAssertEqual(rows.count, 2)
        guard case .readyToUnlock = rows[0].status else { return XCTFail("A is redeemable") }
        guard case .undefined = rows[1].status else { return XCTFail("B has no redeem request") }
    }

    func testParachainCountdownAtEndOfRoundIsZero() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        try state.process(delegationInfos: [fixture.delegation(address: "A")])
        try state.process(roundInfo: fixture.round(first: 100, length: 100))
        state.process(currentBlock: 200)
        XCTAssertEqual(try fixture.rows(state).first?.nextRoundInterval, 0)
    }

    func testParachainLateBlockCannotUnderflowCountdown() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        try state.process(delegationInfos: [fixture.delegation(address: "A")])
        try state.process(roundInfo: fixture.round(first: 100, length: 100))
        state.process(currentBlock: 201)
        XCTAssertEqual(try fixture.rows(state).first?.nextRoundInterval, 0)
    }

    func testParachainZeroLengthRoundDoesNotCreateInfiniteCountdown() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        try state.process(delegationInfos: [fixture.delegation(address: "A")])
        try state.process(roundInfo: fixture.round(first: 100, length: 0))
        state.process(currentBlock: 99)
        XCTAssertNil(try fixture.rows(state).first?.nextRoundInterval)
    }

    func testParachainRoundEndAdditionCannotOverflowBlockWidth() throws {
        let fixture = try StakingViewFixture()
        let state = ParachainState(stateMachine: fixture.machine, commonData: fixture.common)
        try state.process(delegationInfos: [fixture.delegation(address: "A")])
        try state.process(roundInfo: fixture.round(first: UInt32.max - 10, length: 100))
        state.process(currentBlock: UInt32.max)
        let remaining = try XCTUnwrap(try fixture.rows(state).first?.nextRoundInterval)
        XCTAssertEqual(remaining, 90 * 864, accuracy: 0.001)
    }
}

private struct StakingViewFixture {
    let machine = StakingStateMachine()
    let accountId = Data(repeating: 1, count: 32)
    let chainAsset: ChainAsset
    let common: StakingStateCommonData
    let stash: StashItem
    let ledger: StakingLedger
    let nomination: Nomination
    let prefs: ValidatorPrefs

    init() throws {
        let chain = ChainModelGenerator.generate(count: 1)[0]
        let asset = ChainModelGenerator.generateAssetWithId("0", symbol: "TEST", assetPresicion: 2)
        chainAsset = ChainAsset(chain: chain, asset: asset)
        let address = try SS58AddressFactory().address(fromAccountId: accountId, type: 0)
        stash = StashItem(stash: address, controller: address)
        common = StakingStateCommonData.empty.byReplacing(chainAsset: chainAsset).byReplacing(address: address)
        ledger = try JSONDecoder().decode(StakingLedger.self, from: Data("""
        {"stash":"AQID","total":"1000","active":"500","unlocking":[],"claimedRewards":[]}
        """.utf8))
        nomination = try JSONDecoder().decode(Nomination.self, from: Data("""
        {"targets":["AQID"],"submittedIn":"10"}
        """.utf8))
        prefs = try JSONDecoder().decode(ValidatorPrefs.self, from: Data("""
        {"commission":"10","blocked":false}
        """.utf8))
    }

    func factory() -> StakingStateViewModelFactory {
        StakingStateViewModelFactory(analyticsRewardsViewModelFactoryBuilder: { asset, balanceFactory in
            AnalyticsRewardsViewModelFactory(
                assetInfo: asset.assetDisplayInfo,
                balanceViewModelFactory: balanceFactory,
                calendar: Calendar(identifier: .gregorian)
            )
        }, selectedMetaAccount: AccountGenerator.generateMetaAccount(), eventCenter: EventCenter())
    }

    func bonded(common: StakingStateCommonData? = nil) -> BondedState {
        BondedState(
            stateMachine: machine,
            commonData: common ?? self.common,
            stashItem: stash,
            ledgerInfo: ledger,
            totalReward: nil,
            payee: nil
        )
    }

    func nominator(common: StakingStateCommonData, stash: StashItem? = nil) -> NominatorState {
        NominatorState(
            stateMachine: machine,
            commonData: common,
            stashItem: stash ?? self.stash,
            ledgerInfo: ledger,
            nomination: nomination,
            totalReward: nil,
            payee: nil
        )
    }

    func validator(common: StakingStateCommonData, stash: StashItem? = nil) -> ValidatorState {
        ValidatorState(
            stateMachine: machine,
            commonData: common,
            stashItem: stash ?? self.stash,
            ledgerInfo: ledger,
            prefs: prefs,
            totalReward: nil,
            payee: nil
        )
    }

    func exposures(_ accounts: [Data]) throws -> [IndividualExposure] {
        try accounts.map { account in
            let json = ["who": account.base64EncodedString(), "value": "500"]
            return try JSONDecoder().decode(IndividualExposure.self, from: JSONSerialization.data(withJSONObject: json))
        }
    }

    func delegation(address: String) throws -> ParachainStakingDelegationInfo {
        let json = ["owner": accountId.base64EncodedString(), "amount": "500"]
        let delegation = try JSONDecoder().decode(
            ParachainStakingDelegation.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
        let collator = ParachainStakingCandidateInfo(
            address: address,
            owner: Data(repeating: 2, count: 32),
            amount: .init(value: 500),
            metadata: nil,
            identity: nil,
            subqueryData: nil
        )
        return ParachainStakingDelegationInfo(delegation: delegation, collator: collator)
    }

    func round(first: UInt32, length: UInt32) throws -> ParachainStakingRoundInfo {
        let json = ["current": "10", "first": String(first), "length": String(length)]
        return try JSONDecoder().decode(
            ParachainStakingRoundInfo.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
    }

    func request() throws -> ParachainStakingScheduledRequest {
        let json: [String: Any] = [
            "delegator": accountId.base64EncodedString(),
            "whenExecutable": "10",
            "action": ["Revoke", "500"]
        ]
        return try JSONDecoder().decode(
            ParachainStakingScheduledRequest.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
    }

    func rows(_ state: ParachainState) throws -> [DelegationViewModelProtocol] {
        let factory = factory()
        guard case let .delegations(_, rows, _, _) = factory.createViewModel(from: state) else {
            XCTFail("Expected delegation view")
            return []
        }
        return try XCTUnwrap(rows).map { $0.contentViewModel.value(for: Locale(identifier: "en")) }
    }
}
