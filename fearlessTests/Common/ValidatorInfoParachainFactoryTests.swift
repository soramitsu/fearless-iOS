import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ValidatorInfoParachainFactoryTests: XCTestCase {
    private let fixture = ValidatorInfoFactoryFixture()

    func testMetadataUsesAssetPrecisionForAllExposureAmounts() throws {
        let state = try state(metadata: metadata())
        let model = try model(state)
        let exposure = try exposure(model)
        XCTAssertEqual(exposure.delegations, "3")
        XCTAssertEqual(exposure.totalStake.amount, "20.000 TST")
        XCTAssertEqual(exposure.selfBonded, "4.000 TST")
        XCTAssertEqual(exposure.effectiveAmountBonded, "16.000 TST")
        XCTAssertEqual(exposure.minimumBond, "5.000 TST")
        XCTAssertEqual(exposure.estimatedReward, "12.50% APR")
        XCTAssertTrue(exposure.oversubscribed)
        XCTAssertNil(model.staking.slashed)
    }

    func testMetadataStakeRowsReconcileWithoutApplyingPrecisionTwice() throws {
        let rows = try XCTUnwrap(factory().buildStakingAmountViewModels(
            viewModelState: state(metadata: metadata()), priceData: nil
        )).map { $0.value(for: fixture.locale) }
        XCTAssertEqual(rows.map(\.balance.amount), ["4.000 TST", "16.000 TST", "20.000 TST"])
        XCTAssertTrue(rows.allSatisfy { !$0.title.isEmpty && $0.balance.price == nil })
    }

    func testAbsentMetadataKeepsAddressAndIdentityWithoutClaimingElectionOrSlashing() throws {
        let state = try state(metadata: nil)
        let model = try model(state)
        guard case let .unelected(commission) = model.staking.status else { return XCTFail("Invented election") }
        XCTAssertNil(commission)
        XCTAssertNil(model.staking.slashed)
        XCTAssertEqual(model.account.address, "collator-address")
        XCTAssertEqual(model.account.name, "parent / child")
        XCTAssertNil(model.account.icon)
        XCTAssertEqual(fixture.identityValues(model), [
            "text:Reviewed Entity", "email:reviewed@example.invalid", "web:https://example.invalid",
            "twitter:reviewed", "riot:reviewed:example.invalid"
        ])
    }

    func testAbsentMetadataProducesZeroStakeRows() throws {
        let rows = try XCTUnwrap(factory().buildStakingAmountViewModels(
            viewModelState: state(metadata: nil), priceData: nil
        ))
        XCTAssertEqual(rows.map { $0.value(for: fixture.locale).balance.amount }, ["0.000 TST", "0.000 TST", "0.000 TST"])
    }

    func testPartialAndEmptyCapacityDoNotClaimOversubscription() throws {
        for capacity in ["Partial", "Empty"] {
            XCTAssertFalse(try exposure(model(state(metadata: metadata(capacity: capacity)))).oversubscribed)
        }
    }

    func testMissingAprDefaultsToZeroWithoutChangingStakeAmounts() throws {
        let candidate = try candidate(metadata: metadata(), apr: nil)
        let model = try model(ValidatorInfoParachainViewModelState(collatorInfo: candidate))
        let exposure = try exposure(model)
        XCTAssertEqual(exposure.estimatedReward, "0.00% APR")
        XCTAssertEqual(exposure.totalStake.amount, "20.000 TST")
    }

    func testWrongFlowStateCannotProduceACollatorScreenOrStakeRows() {
        let state = ValidatorInfoRelaychainViewModelState()
        XCTAssertNil(factory().buildViewModel(viewModelState: state, priceData: nil, locale: fixture.locale))
        XCTAssertNil(factory().buildStakingAmountViewModels(viewModelState: state, priceData: nil))
    }

    private func factory() -> ValidatorInfoParachainViewModelFactory {
        let asset = ChainModelGenerator.generateAssetWithId("stake", symbol: "TST", assetPresicion: 2)
        let chain = ChainModelGenerator.generateChain(generatingAssets: 0, addressPrefix: 42)
        return ValidatorInfoParachainViewModelFactory(
            iconGenerator: fixture.icon, balanceViewModelFactory: fixture.balance,
            chainAsset: ChainAsset(chain: chain, asset: asset)
        )
    }

    private func model(_ state: ValidatorInfoParachainViewModelState) throws -> ValidatorInfoViewModel {
        try XCTUnwrap(factory().buildViewModel(viewModelState: state, priceData: nil, locale: fixture.locale))
    }

    private func exposure(_ model: ValidatorInfoViewModel) throws -> ValidatorInfoViewModel.ParachainExposure {
        guard case let .electedParachain(exposure) = model.staking.status else {
            XCTFail("Expected elected collator")
            throw URLError(.badServerResponse)
        }
        return exposure
    }

    private func state(metadata: ParachainStakingCandidateMetadata?) throws -> ValidatorInfoParachainViewModelState {
        try ValidatorInfoParachainViewModelState(collatorInfo: candidate(metadata: metadata))
    }

    private func candidate(
        metadata: ParachainStakingCandidateMetadata?, apr: Double? = 12.5
    ) throws -> ParachainStakingCandidateInfo {
        try ParachainStakingCandidateInfo(
            address: "collator-address", owner: Data(repeating: 3, count: 32), amount: AmountDecimal(value: 20),
            metadata: metadata, identity: fixture.fullIdentity(),
            subqueryData: apr.map { SubqueryCollatorAprInfo(collatorId: "collator-address", apr: $0) }
        )
    }

    private func metadata(capacity: String = "Full") throws -> ParachainStakingCandidateMetadata {
        let data = try JSONSerialization.data(withJSONObject: [
            "bond": "400", "delegationCount": "3", "totalCounted": "2000",
            "lowestTopDelegationAmount": "500", "highestBottomDelegationAmount": "200",
            "lowestBottomDelegationAmount": "100", "topCapacity": [capacity], "bottomCapacity": ["Partial"],
            "status": ["Active"]
        ])
        return try JSONDecoder().decode(ParachainStakingCandidateMetadata.self, from: data)
    }
}
