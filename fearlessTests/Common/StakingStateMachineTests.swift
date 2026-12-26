import BigInt
import Foundation
import XCTest
@testable import fearless

final class StakingStateMachineTests: XCTestCase {
    func testInitialStateWaitsForStashAndAbsenceBecomesNoStash() {
        let machine = StakingStateMachine()
        XCTAssertTrue(machine.state is InitialRelaychainStakingState)
        machine.state.process(stashItem: nil)
        XCTAssertTrue(machine.state is NoStashState)
        machine.state.process(stashItem: stash)
        XCTAssertEqual((machine.state as? StashState)?.stashItem, stash)
    }

    func testNominatorResolutionWorksForEveryLedgerNominationPreferenceArrivalOrder() throws {
        for order in permutations([0, 1, 2]) {
            let machine = makeStashMachine()
            let ledger = try makeLedger()
            let nomination = try makeNomination()
            for event in order {
                switch event {
                case 0: machine.state.process(ledgerInfo: ledger)
                case 1: machine.state.process(nomination: nomination)
                default: machine.state.process(validatorPrefs: nil)
                }
            }
            let state = try XCTUnwrap(machine.state as? NominatorState, "arrival order \(order)")
            XCTAssertEqual(state.ledgerInfo, ledger)
            XCTAssertEqual(state.nomination, nomination)
            XCTAssertEqual(state.stashItem, stash)
        }
    }

    func testValidatorResolutionWorksForEveryLedgerNominationPreferenceArrivalOrder() throws {
        for order in permutations([0, 1, 2]) {
            let machine = makeStashMachine()
            let ledger = try makeLedger()
            let prefs = try makePrefs()
            for event in order {
                switch event {
                case 0: machine.state.process(ledgerInfo: ledger)
                case 1: machine.state.process(nomination: nil)
                default: machine.state.process(validatorPrefs: prefs)
                }
            }
            let state = try XCTUnwrap(machine.state as? ValidatorState, "arrival order \(order)")
            XCTAssertEqual(state.ledgerInfo, ledger)
            XCTAssertEqual(state.prefs, prefs)
        }
    }

    func testBondedResolutionWorksForEveryLedgerAndAbsentRoleArrivalOrder() throws {
        for order in permutations([0, 1, 2]) {
            let machine = makeStashMachine()
            let ledger = try makeLedger()
            for event in order {
                switch event {
                case 0: machine.state.process(ledgerInfo: ledger)
                case 1: machine.state.process(nomination: nil)
                default: machine.state.process(validatorPrefs: nil)
                }
            }
            XCTAssertEqual((machine.state as? BondedState)?.ledgerInfo, ledger, "arrival order \(order)")
        }
    }

    func testPendingBondedRetainsStateUntilLedgerArrives() throws {
        let machine = makeStashMachine()
        machine.state.process(nomination: nil)
        machine.state.process(validatorPrefs: nil)
        XCTAssertTrue(machine.state is PendingBondedState)
        machine.state.process(ledgerInfo: nil)
        XCTAssertTrue(machine.state is PendingBondedState)
        try machine.state.process(ledgerInfo: makeLedger())
        XCTAssertTrue(machine.state is BondedState)
    }

    func testPendingNominationKeepsLatestTargetsBeforeLedgerArrives() throws {
        let machine = makeStashMachine()
        try machine.state.process(nomination: makeNomination(era: 1))
        XCTAssertTrue(machine.state is PendingNominatorState)
        let latest = try makeNomination(era: 2)
        machine.state.process(nomination: latest)
        try machine.state.process(ledgerInfo: makeLedger())
        XCTAssertEqual((machine.state as? NominatorState)?.nomination, latest)
    }

    func testPendingValidationKeepsLatestPreferencesBeforeLedgerArrives() throws {
        let machine = makeStashMachine()
        try machine.state.process(validatorPrefs: makePrefs(commission: 10))
        XCTAssertTrue(machine.state is PendingValidatorState)
        let latest = try makePrefs(commission: 20)
        machine.state.process(validatorPrefs: latest)
        try machine.state.process(ledgerInfo: makeLedger())
        XCTAssertEqual((machine.state as? ValidatorState)?.prefs, latest)
    }

    func testPendingRolesCanBeRemovedBeforeLedgerArrives() throws {
        for validator in [false, true] {
            let machine = makeStashMachine()
            if validator {
                try machine.state.process(validatorPrefs: makePrefs())
                machine.state.process(validatorPrefs: nil)
            } else {
                try machine.state.process(nomination: makeNomination())
                machine.state.process(nomination: nil)
            }
            XCTAssertTrue(machine.state is PendingBondedState)
            try machine.state.process(ledgerInfo: makeLedger())
            XCTAssertTrue(machine.state is BondedState)
        }
    }

    func testBondedAccountCanNominateThenValidateAndRemoveRole() throws {
        let machine = try makeBondedMachine()
        try machine.state.process(nomination: makeNomination())
        XCTAssertTrue(machine.state is NominatorState)
        try machine.state.process(validatorPrefs: makePrefs())
        XCTAssertTrue(machine.state is ValidatorState)
        machine.state.process(validatorPrefs: nil)
        XCTAssertTrue(machine.state is BondedState)
    }

    func testValidatorCanNominateThenRemoveNomination() throws {
        let machine = try makeBondedMachine()
        try machine.state.process(validatorPrefs: makePrefs())
        try machine.state.process(nomination: makeNomination())
        XCTAssertTrue(machine.state is NominatorState)
        machine.state.process(nomination: nil)
        XCTAssertTrue(machine.state is BondedState)
    }

    func testActiveRoleReceivesUpdatedLedgerWithoutLosingRole() throws {
        for role in 0 ..< 3 {
            let machine = try makeBondedMachine()
            if role == 1 {
                try machine.state.process(nomination: makeNomination())
            }
            if role == 2 {
                try machine.state.process(validatorPrefs: makePrefs())
            }
            let current = try XCTUnwrap(machine.state as? BaseStakingState)
            let updated = try makeLedger(active: 700)
            machine.state.process(ledgerInfo: updated)
            XCTAssertTrue((machine.state as? BaseStakingState) === current)
            let ledger = (machine.state as? BondedState)?.ledgerInfo
                ?? (machine.state as? NominatorState)?.ledgerInfo
                ?? (machine.state as? ValidatorState)?.ledgerInfo
            XCTAssertEqual(ledger, updated)
        }
    }

    func testMissingLedgerFallsBackToStashForEveryActiveRole() throws {
        for role in 0 ..< 3 {
            let machine = try makeBondedMachine()
            if role == 1 {
                try machine.state.process(nomination: makeNomination())
            }
            if role == 2 {
                try machine.state.process(validatorPrefs: makePrefs())
            }
            machine.state.process(ledgerInfo: nil)
            let state = try XCTUnwrap(machine.state as? StashState)
            XCTAssertNil(state.ledgerInfo)
            XCTAssertEqual(state.stashItem, stash)
        }
    }

    func testLedgerRefreshPreservesKnownPayoutDestinationForEveryActiveRole() throws {
        for role in 0 ..< 3 {
            let machine = try makeBondedMachine()
            if role == 1 {
                try machine.state.process(nomination: makeNomination())
            }
            if role == 2 {
                try machine.state.process(validatorPrefs: makePrefs())
            }
            machine.state.process(payee: .controller)
            machine.state.process(ledgerInfo: nil)
            let state = try XCTUnwrap(machine.state as? StashState)
            guard case .controller? = state.payee else { return XCTFail("Lost payout destination for role \(role)") }
        }
    }

    func testSameStashRefreshPreservesBondedStateButChangedStashClearsLedger() throws {
        let machine = try makeBondedMachine()
        let current = try XCTUnwrap(machine.state as? BondedState)
        machine.state.process(stashItem: stash)
        XCTAssertTrue((machine.state as? BondedState) === current)
        let next = StashItem(stash: "New stash", controller: "New controller")
        machine.state.process(stashItem: next)
        let state = try XCTUnwrap(machine.state as? StashState)
        XCTAssertEqual(state.stashItem, next)
        XCTAssertNil(state.ledgerInfo)
        XCTAssertNil(state.payee)
    }

    func testRemovedStashResetsEveryActiveRole() throws {
        for role in 0 ..< 3 {
            let machine = try makeBondedMachine()
            if role == 1 {
                try machine.state.process(nomination: makeNomination())
            }
            if role == 2 {
                try machine.state.process(validatorPrefs: makePrefs())
            }
            machine.state.process(stashItem: nil)
            XCTAssertTrue(machine.state is NoStashState)
        }
    }

    func testAddressChangeResetsRoleAndAccountSpecificRewards() throws {
        let machine = try makeBondedMachine()
        machine.state.process(subqueryRewards: ([], .month))
        machine.state.process(minStake: 10)
        machine.state.process(address: "New address")
        let state = try XCTUnwrap(machine.state as? InitialRelaychainStakingState)
        XCTAssertEqual(state.commonData.address, "New address")
        XCTAssertNil(state.commonData.accountInfo)
        XCTAssertNil(state.commonData.subqueryRewards?.0)
        XCTAssertEqual(state.commonData.minStake, 10)
    }

    func testRepeatedAddressDoesNotResetCurrentStakingRole() throws {
        let machine = makeStashMachine()
        machine.state.process(address: "Alice")
        machine.state.process(stashItem: stash)
        try machine.state.process(ledgerInfo: makeLedger())
        try machine.state.process(nomination: makeNomination())
        let state = try XCTUnwrap(machine.state as? NominatorState)
        machine.state.process(address: "Alice")
        XCTAssertTrue((machine.state as? NominatorState) === state)
    }

    func testCommonDataUpdatesPreserveIndependentLimitsAndNotifyDelegate() throws {
        let machine = try makeBondedMachine()
        let delegate = StateChangeRecorder()
        machine.delegate = delegate
        machine.state.process(minStake: 10)
        machine.state.process(maxNominatorsPerValidator: 20)
        machine.state.process(minNominatorBond: 30)
        machine.state.process(counterForNominators: 40)
        machine.state.process(maxNominatorsCount: 50)
        let state = try XCTUnwrap(machine.state as? BondedState)
        XCTAssertEqual(state.commonData.minStake, 10)
        XCTAssertEqual(state.commonData.maxNominatorsPerValidator, 20)
        XCTAssertEqual(state.commonData.minNominatorBond, 30)
        XCTAssertEqual(state.commonData.counterForNominators, 40)
        XCTAssertEqual(state.commonData.maxNominatorsCount, 50)
        XCTAssertEqual(delegate.count, 5)
        machine.state.process(minStake: nil)
        XCTAssertNil(state.commonData.minStake)
        XCTAssertEqual(state.commonData.maxNominatorsCount, 50)
    }

    func testMachineDoesNotRetainItsDelegateOrStateRetainMachine() throws {
        var machine: StakingStateMachine? = try makeBondedMachine()
        let state = try XCTUnwrap(machine?.state as? BondedState)
        weak var weakMachine = machine
        var delegate: StateChangeRecorder? = StateChangeRecorder()
        weak var weakDelegate = delegate
        machine?.delegate = delegate
        delegate = nil
        XCTAssertNil(weakDelegate)
        machine = nil
        XCTAssertNil(weakMachine)
        state.process(ledgerInfo: nil)
        state.process(nomination: nil)
        state.process(validatorPrefs: nil)
        XCTAssertNil(state.stateMachine)
    }
}

private extension StakingStateMachineTests {
    var stash: StashItem {
        StashItem(stash: "Alice", controller: "Bob")
    }

    func makeStashMachine() -> StakingStateMachine {
        let machine = StakingStateMachine()
        machine.state.process(stashItem: stash)
        return machine
    }

    func makeBondedMachine() throws -> StakingStateMachine {
        let machine = makeStashMachine()
        try machine.state.process(ledgerInfo: makeLedger())
        machine.state.process(nomination: nil)
        machine.state.process(validatorPrefs: nil)
        return machine
    }

    func makeLedger(active: UInt = 500) throws -> StakingLedger {
        let json = """
        {"stash":"AQID","total":"1000","active":"\(active)","unlocking":[],"claimedRewards":[]}
        """
        return try JSONDecoder().decode(StakingLedger.self, from: Data(json.utf8))
    }

    func makeNomination(era: UInt = 1) throws -> Nomination {
        let json = """
        {"targets":["AQID"],"submittedIn":"\(era)"}
        """
        return try JSONDecoder().decode(Nomination.self, from: Data(json.utf8))
    }

    func makePrefs(commission: UInt = 10) throws -> ValidatorPrefs {
        let json = """
        {"commission":"\(commission)","blocked":false}
        """
        return try JSONDecoder().decode(ValidatorPrefs.self, from: Data(json.utf8))
    }

    func permutations(_ values: [Int]) -> [[Int]] {
        guard !values.isEmpty else { return [[]] }
        return values.flatMap { value in
            permutations(values.filter { $0 != value }).map { [value] + $0 }
        }
    }
}

private final class StateChangeRecorder: StakingStateMachineDelegate {
    var count = 0
    func stateMachineDidChangeState(_: StakingStateMachineProtocol) {
        count += 1
    }
}
