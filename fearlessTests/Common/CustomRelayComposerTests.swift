import Foundation
import XCTest
@testable import fearless

final class CustomRelayComposerTests: XCTestCase {
    let fixture = CustomValidatorFixture()

    func testDefaultFilterKeepsUnnamedSlashedAndOversubscribedCandidates() {
        let validators = [fixture.relay("unnamed", identity: nil), fixture.relay("slashed", slashed: true),
                          fixture.relay("full", oversubscribed: true)]
        let result = CustomValidatorRelaychainListComposer(filter: .defaultFilter()).compose(from: validators)
        XCTAssertEqual(Set(result.map(\.address)), ["unnamed", "slashed", "full"])
    }

    func testIdentityFilterKeepsAnExistingUnnamedNomination() {
        let validators = [fixture.relay("unnamed", identity: nil), fixture.relay("named"),
                          fixture.relay("mine", identity: nil, nominated: true)]
        let result = CustomValidatorRelaychainListComposer(filter: .init(allowsNoIdentity: false))
            .compose(from: validators)
        XCTAssertEqual(Set(result.map(\.address)), ["named", "mine"])
    }

    func testOversubscriptionFilterKeepsAnExistingNomination() {
        let validators = [fixture.relay("full", oversubscribed: true), fixture.relay("available"),
                          fixture.relay("mine", oversubscribed: true, nominated: true)]
        let result = CustomValidatorRelaychainListComposer(filter: .init(allowsOversubscribed: false))
            .compose(from: validators)
        XCTAssertEqual(Set(result.map(\.address)), ["available", "mine"])
    }

    func testSlashFilterKeepsAnExistingNomination() {
        let validators = [fixture.relay("slashed", slashed: true), fixture.relay("clean"),
                          fixture.relay("mine", slashed: true, nominated: true)]
        let result = CustomValidatorRelaychainListComposer(filter: .init(allowsSlashed: false))
            .compose(from: validators)
        XCTAssertEqual(Set(result.map(\.address)), ["clean", "mine"])
    }

    func testRecommendedFilterCombinesAllRestrictionsWithoutLosingExistingNomination() {
        let validators = [fixture.relay("unnamed", identity: nil), fixture.relay("slashed", slashed: true),
                          fixture.relay("full", oversubscribed: true), fixture.relay("clean"),
                          fixture.relay("mine", identity: nil, slashed: true, oversubscribed: true, nominated: true)]
        let result = CustomValidatorRelaychainListComposer(filter: .recommendedFilter()).compose(from: validators)
        XCTAssertEqual(Set(result.map(\.address)), ["clean", "mine"])
    }

    func testEachSortUsesItsOwnMetricRatherThanInputOrder() {
        let validators = [fixture.relay("A", reward: 5, total: 100, delegated: 70),
                          fixture.relay("B", reward: 20, total: 60, delegated: 50),
                          fixture.relay("C", reward: 10, total: 80, delegated: 10)]
        let cases: [(CustomValidatorRelaychainListFilter.CustomValidatorListSort, [String])] = [
            (.estimatedReward, ["B", "C", "A"]), (.totalStake, ["A", "C", "B"]), (.ownStake, ["C", "A", "B"])
        ]
        for (sort, expected) in cases {
            let result = CustomValidatorRelaychainListComposer(filter: .init(sortedBy: sort)).compose(from: validators)
            XCTAssertEqual(result.map(\.address), expected)
        }
    }

    func testClusterLimitKeepsHighestRewardPerParentAndIndependentValidators() {
        let identity = AccountIdentity(name: "child", parentAddress: "parent")
        let validators = [fixture.relay("low", reward: 5, identity: identity),
                          fixture.relay("high", reward: 20, identity: identity), fixture.relay(
                              "independent",
                              reward: 10
                          )]
        let limited = CustomValidatorRelaychainListComposer(filter: .init(allowsClusters: .limited(amount: 1)))
        XCTAssertEqual(limited.compose(from: validators).map(\.address), ["high", "independent"])
        let unlimited = CustomValidatorRelaychainListComposer(filter: .defaultFilter())
        XCTAssertEqual(unlimited.compose(from: validators).map(\.address), ["high", "independent", "low"])
    }

    func testClusterIdentityUsesParentAddressRatherThanDisplayName() {
        let validators = [fixture.relay("A", reward: 20, identity: AccountIdentity(name: "same", parentAddress: "one")),
                          fixture.relay("B", reward: 10, identity: AccountIdentity(name: "same", parentAddress: "two"))]
        let result = CustomValidatorRelaychainListComposer(filter: .init(allowsClusters: .limited(amount: 1)))
            .compose(from: validators)
        XCTAssertEqual(result.map(\.address), ["A", "B"])
    }

    func testEmptyInputAndAllFilteredInputDoNotInventCandidates() {
        let composer = CustomValidatorRelaychainListComposer(filter: .recommendedFilter())
        XCTAssertTrue(composer.compose(from: []).isEmpty)
        XCTAssertTrue(composer.compose(from: [fixture.relay("unnamed", identity: nil)]).isEmpty)
    }
}
