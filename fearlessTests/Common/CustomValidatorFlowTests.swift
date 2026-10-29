import Foundation
import XCTest
@testable import fearless

final class CustomValidatorFlowTests: XCTestCase {
    let fixture = CustomValidatorFixture()

    func testRelayFilterChangeAndClearPreserveSelectionAndRejectAnotherFlow() {
        let hidden = fixture.relay("hidden", identity: nil)
        let state = fixture.relayState([hidden, fixture.relay("named")], selected: [hidden])
        XCTAssertTrue(state.filterApplied)
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named"])
        state.clearFilter()
        XCTAssertFalse(state.filterApplied)
        XCTAssertEqual(Set(state.filteredValidatorList.map(\.address)), ["named", "hidden"])
        state.updateFilter(with: .parachain(filter: .recommendedFilter()))
        XCTAssertFalse(state.filterApplied)
        state.updateFilter(with: .relaychain(filter: .recommendedFilter()))
        XCTAssertEqual(state.filteredValidatorList.map(\.address), ["named"])
        XCTAssertEqual(state.selectedValidatorList.items.map(\.address), ["hidden"])
    }

    func testInfoFlowsResolveByIdentityAndRejectMissingOrFilteredAddresses() {
        let hidden = fixture.relay("hidden", identity: nil)
        let state = fixture.relayState([fixture.relay("relay"), hidden])
        guard case let .relaychain(validator, _) = state.validatorInfoFlow(address: "relay") else {
            return XCTFail("Expected selected relay validator info")
        }
        XCTAssertEqual(validator?.address, "relay")
        XCTAssertNil(state.validatorInfoFlow(address: "hidden"))
        XCTAssertNil(state.validatorInfoFlow(address: "unknown"))
        let parachain = fixture.parachainState([fixture.candidate("collator")])
        guard case let .parachain(candidate) = parachain.validatorInfoFlow(address: "collator") else {
            return XCTFail("Expected selected collator info")
        }
        XCTAssertEqual(candidate.address, "collator")
        XCTAssertNil(parachain.validatorInfoFlow(address: "unknown"))
    }

    func testSearchFlowsIncludeFullCatalogueAndCurrentSelectionWithStateAsDelegate() {
        let validator = fixture.relay("hidden", identity: nil)
        let relay = fixture.relayState([validator], selected: [validator])
        guard case let .relaychain(all, selected, delegate) = relay.validatorSearchFlow() else {
            return XCTFail("Expected relay search")
        }
        XCTAssertEqual(all.map(\.address), ["hidden"])
        XCTAssertEqual(selected.map(\.address), ["hidden"])
        delegate.validatorSearchDidUpdate(selectedValidatorList: [])
        XCTAssertTrue(relay.selectedValidatorList.items.isEmpty)
        let candidate = fixture.candidate("collator", identity: false)
        let parachain = fixture.parachainState([candidate], selected: [candidate])
        guard case let .parachain(allCandidates, selectedCandidates, collatorDelegate) = parachain
            .validatorSearchFlow() else {
            return XCTFail("Expected collator search")
        }
        XCTAssertEqual(allCandidates.map(\.address), ["collator"])
        XCTAssertEqual(selectedCandidates.map(\.address), ["collator"])
        collatorDelegate.validatorSearchDidUpdate(selectedValidatorList: [])
        XCTAssertTrue(parachain.selectedValidatorList.items.isEmpty)
    }

    func testRelaySelectedFlowPreservesTargetOrderLimitAndInitiatedBonding() {
        let validators = [fixture.relay("A"), fixture.relay("B")]
        let state = fixture.relayState(validators, selected: [validators[1], validators[0]], limit: 16)
        guard case let .relaychainInitiated(targets, limit, bonding) = state.selectedValidatorListFlow() else {
            return XCTFail("Expected relay initiation")
        }
        XCTAssertEqual(targets.map(\.address), ["B", "A"])
        XCTAssertEqual(limit, 16)
        XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
        XCTAssertNil(state.selectValidatorsConfirmFlow())
        state.performDeselect()
        XCTAssertNil(state.selectedValidatorListFlow())
    }

    func testPoolInitiatedSelectedFlowRetainsPoolIdentityAndBonding() {
        let validators = [fixture.relay("A")]
        let shared = SharedList(items: validators)
        let flow = CustomValidatorListFlow.poolInitiated(
            validatorList: validators, recommendedValidatorList: [], selectedValidatorList: shared,
            poolId: 37, maxTargets: 16, bonding: fixture.bonding
        )
        let state = CustomValidatorListRelaychainViewModelState(
            baseFlow: flow, fullValidatorList: validators, recommendedValidatorList: [],
            selectedValidatorList: shared, maxTargets: 16
        )
        guard case let .poolInitiated(targets, poolId, limit, bonding) = state.selectedValidatorListFlow() else {
            return XCTFail("Expected pool initiation")
        }
        XCTAssertEqual(targets.map(\.address), ["A"])
        XCTAssertEqual(poolId, 37)
        XCTAssertEqual(limit, 16)
        XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
    }

    func testParachainConfirmationPreservesSelectedCandidateLimitAndBonding() {
        let candidates = [fixture.candidate("A"), fixture.candidate("B")]
        let state = fixture.parachainState(candidates)
        XCTAssertNil(state.selectValidatorsConfirmFlow())
        state.changeValidatorSelection(address: "B")
        guard case let .parachain(target, limit, bonding) = state.selectValidatorsConfirmFlow() else {
            return XCTFail("Expected collator confirmation")
        }
        XCTAssertEqual(target, candidates[1])
        XCTAssertEqual(limit, 1)
        XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
        guard case let .parachain(selected, selectedLimit, selectedBonding) = state.selectedValidatorListFlow() else {
            return XCTFail("Expected selected collators")
        }
        XCTAssertEqual(selected, [candidates[1]])
        XCTAssertEqual(selectedLimit, 1)
        XCTAssertEqual(selectedBonding.amount, Decimal(1234) / 100)
    }

    func testExistingRelayAndPoolFlowsRetainControllerPayoutAndNomination() {
        let validators = [fixture.relay("B"), fixture.relay("A")]
        let shared = SharedList(items: validators)
        let existing = fixture.existing(validators)
        let flows: [CustomValidatorListFlow] = [
            .relaychainExisting(
                validatorList: validators, recommendedValidatorList: [], selectedValidatorList: shared,
                maxTargets: 16, bonding: existing
            ),
            .poolExisting(
                validatorList: validators, recommendedValidatorList: [], selectedValidatorList: shared,
                poolId: 37, maxTargets: 16, bonding: existing
            )
        ]
        for (index, flow) in flows.enumerated() {
            let state = CustomValidatorListRelaychainViewModelState(
                baseFlow: flow, fullValidatorList: validators, recommendedValidatorList: [],
                selectedValidatorList: shared, maxTargets: 16
            )
            let bonding: ExistingBonding
            switch state.selectedValidatorListFlow() {
            case let .relaychainExisting(selected, maxTargets, value):
                XCTAssertEqual(index, 0)
                XCTAssertEqual(selected.map(\.address), ["B", "A"])
                XCTAssertEqual(maxTargets, 16)
                bonding = value
            case let .poolExisting(selected, poolId, maxTargets, value):
                XCTAssertEqual(index, 1)
                XCTAssertEqual(poolId, 37)
                XCTAssertEqual(selected.map(\.address), ["B", "A"])
                XCTAssertEqual(maxTargets, 16)
                bonding = value
            default:
                return XCTFail("Expected existing nomination flow")
            }
            XCTAssertEqual(bonding.stashAddress, "stash")
            XCTAssertEqual(bonding.controllerAccount.accountId, Data(repeating: 9, count: 32))
            XCTAssertEqual(bonding.amount, Decimal(1234) / 100)
            XCTAssertEqual(bonding.selectedTargets?.map(\.address), ["B", "A"])
            guard case let .payout(recipient) = bonding.rewardDestination else {
                return XCTFail("Expected the original separate reward recipient")
            }
            XCTAssertEqual(recipient, "separate-recipient")
        }
    }
}
