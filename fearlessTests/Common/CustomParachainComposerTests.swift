import Foundation
import XCTest
@testable import fearless

final class CustomParachainComposerTests: XCTestCase {
    let fixture = CustomValidatorFixture()

    func testIdentityFilterRejectsUnnamedCandidateAndDefaultRestoresIt() {
        let validators = [fixture.candidate("named"), fixture.candidate("unnamed", identity: false)]
        let restricted = CustomValidatorParachainListComposer(filter: .recommendedFilter(), chainAsset: fixture.asset)
        XCTAssertEqual(restricted.compose(from: validators, stakeAmount: 5).map(\.address), ["named"])
        let all = CustomValidatorParachainListComposer(filter: .defaultFilter(), chainAsset: fixture.asset)
        XCTAssertEqual(Set(all.compose(from: validators, stakeAmount: 5).map(\.address)), ["named", "unnamed"])
    }

    func testFullCandidateRequiresStrictlyMoreThanLowestTopDelegationInAssetUnits() throws {
        let candidate = try fixture.candidate("full", metadata: fixture.metadata(topMinimum: "500", full: true))
        let composer = CustomValidatorParachainListComposer(filter: .recommendedFilter(), chainAsset: fixture.asset)
        XCTAssertTrue(composer.compose(from: [candidate], stakeAmount: Decimal(499) / 100).isEmpty)
        XCTAssertTrue(composer.compose(from: [candidate], stakeAmount: 5).isEmpty)
        XCTAssertEqual(composer.compose(from: [candidate], stakeAmount: Decimal(501) / 100).map(\.address), ["full"])
    }

    func testAvailableCandidateDoesNotRequireDisplacingTheLowestTopDelegation() throws {
        let candidate = try fixture.candidate("available", metadata: fixture.metadata(topMinimum: "500", full: false))
        let composer = CustomValidatorParachainListComposer(filter: .recommendedFilter(), chainAsset: fixture.asset)
        XCTAssertEqual(composer.compose(from: [candidate], stakeAmount: 1).map(\.address), ["available"])
    }

    func testAllowingOversubscribedCandidatesBypassesTheDisplacementThreshold() throws {
        let candidate = try fixture.candidate("full", metadata: fixture.metadata(topMinimum: "500", full: true))
        let composer = CustomValidatorParachainListComposer(filter: .defaultFilter(), chainAsset: fixture.asset)
        XCTAssertEqual(composer.compose(from: [candidate], stakeAmount: 1).map(\.address), ["full"])
    }

    func testMissingMetadataAndAprDoNotInventRewardOrDropNamedCandidate() {
        let validators = [fixture.candidate("missing", apr: nil), fixture.candidate("rewarded", apr: 5)]
        let composer = CustomValidatorParachainListComposer(filter: .recommendedFilter(), chainAsset: fixture.asset)
        XCTAssertEqual(composer.compose(from: validators, stakeAmount: 1).map(\.address), ["rewarded", "missing"])
    }

    func testEachSortUsesItsOwnIndependentMetadataMetric() throws {
        let validators = try [
            fixture.candidate("A", apr: 5, metadata: fixture.metadata(
                bond: "200", total: "3000", delegations: "2", bottomMinimum: "100"
            )),
            fixture.candidate("B", apr: 20, metadata: fixture.metadata(
                bond: "100", total: "1000", delegations: "3", bottomMinimum: "200"
            )),
            fixture.candidate("C", apr: 10, metadata: fixture.metadata(
                bond: "300", total: "2000", delegations: "1", bottomMinimum: "300"
            ))
        ]
        let cases: [(CustomValidatorParachainListFilter.CustomValidatorParachainListSort, [String])] = [
            (.estimatedReward, ["B", "C", "A"]), (.effectiveAmountBonded, ["A", "C", "B"]),
            (.ownStake, ["C", "A", "B"]), (.delegations, ["B", "A", "C"]), (.minimumBond, ["C", "B", "A"])
        ]
        for (sort, expected) in cases {
            let composer = CustomValidatorParachainListComposer(
                filter: .init(sortedBy: sort),
                chainAsset: fixture.asset
            )
            XCTAssertEqual(composer.compose(from: validators, stakeAmount: 1).map(\.address), expected)
        }
    }

    func testLargeBondAmountsStayExactlyOrderedAboveDoublePrecision() throws {
        let validators = try [
            fixture.candidate("lower", metadata: fixture.metadata(bond: "9007199254740992")),
            fixture.candidate("higher", metadata: fixture.metadata(bond: "9007199254740993"))
        ]
        let composer = CustomValidatorParachainListComposer(
            filter: .init(sortedBy: .ownStake),
            chainAsset: fixture.asset
        )
        XCTAssertEqual(composer.compose(from: validators, stakeAmount: 1).map(\.address), ["higher", "lower"])
    }

    func testComposingDoesNotMutateOriginalInputOrMetadata() throws {
        let validators = try [
            fixture.candidate("A", apr: 5, metadata: fixture.metadata()),
            fixture.candidate("B", apr: 20)
        ]
        let composer = CustomValidatorParachainListComposer(filter: .defaultFilter(), chainAsset: fixture.asset)
        XCTAssertEqual(composer.compose(from: validators, stakeAmount: 1).map(\.address), ["B", "A"])
        XCTAssertEqual(validators.map(\.address), ["A", "B"])
        XCTAssertEqual(validators.first?.metadata?.lowestTopDelegationAmount, 500)
        XCTAssertTrue(composer.compose(from: [], stakeAmount: 1).isEmpty)
    }
}
