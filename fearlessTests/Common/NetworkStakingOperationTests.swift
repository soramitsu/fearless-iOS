import BigInt
import XCTest
@testable import fearless

final class NetworkStakingOperationTests: XCTestCase {
    private let first = Data(repeating: 1, count: 32)
    private let second = Data(repeating: 2, count: 32)
    private let third = Data(repeating: 3, count: 32)

    func testEmptyEraPreservesNetworkConstants() throws {
        let info = try fetch([])
        XCTAssertEqual(info.baseInfo.minimalBalance, 5)
        XCTAssertEqual(info.baseInfo.lockUpPeriod, 28)
        XCTAssertEqual(info.baseInfo.minStakeAmongActiveNominators, 0)
        XCTAssertEqual(info.relaychainInfo?.activeNominatorsCount, 0)
        XCTAssertEqual(info.relaychainInfo?.totalStake, 0)
        XCTAssertEqual(info.relaychainInfo?.stakingDuration.era, 360)
    }

    func testTotalStakeSumsEachValidatorExactlyOnce() throws {
        let info = try fetch([validator(1, stakes: [100, 50]), validator(2, stakes: [90])])
        XCTAssertEqual(info.relaychainInfo?.totalStake, 260)
    }

    func testActiveNominatorsAreUniqueAcrossValidators() throws {
        let info = try fetch([validator(1, stakes: [100, 50]), validator(2, stakes: [90, 60])])
        XCTAssertEqual(info.relaychainInfo?.activeNominatorsCount, 2)
    }

    func testMinimumAggregatesEachActiveNominatorsStakeAcrossValidators() throws {
        let info = try fetch([validator(1, stakes: [100, 50]), validator(2, stakes: [90, 60])])
        XCTAssertEqual(info.baseInfo.minStakeAmongActiveNominators, 110)
    }

    func testNominatorsOutsideRewardedPrefixDoNotLowerMinimum() throws {
        let info = try fetch([validator(1, stakes: [100, 50, 1])])
        XCTAssertEqual(info.baseInfo.minStakeAmongActiveNominators, 50)
        XCTAssertEqual(info.relaychainInfo?.activeNominatorsCount, 2)
    }

    func testActiveNominatorIncludesStakeOnAnotherNonRewardedValidator() throws {
        let firstValidator = try validator(1, stakes: [100, 50, 1])
        let secondSnapshot = try validator(2, stakes: [1, 20, 100])
        let secondValidator = EraValidatorInfo(
            accountId: secondSnapshot.accountId,
            exposure: ValidatorExposure(
                total: secondSnapshot.exposure.total,
                own: 10,
                others: Array(secondSnapshot.exposure.others.reversed())
            ),
            prefs: secondSnapshot.prefs
        )
        let info = try fetch([firstValidator, secondValidator], maximum: 1)
        XCTAssertEqual(info.baseInfo.minStakeAmongActiveNominators, 101)
        XCTAssertEqual(info.relaychainInfo?.activeNominatorsCount, 2)
    }

    func testZeroRewardLimitProducesNoActiveNominators() throws {
        let info = try fetch([validator(1, stakes: [100, 50])], maximum: 0)
        XCTAssertEqual(info.baseInfo.minStakeAmongActiveNominators, 0)
        XCTAssertEqual(info.relaychainInfo?.activeNominatorsCount, 0)
    }

    func testAbsentLegacyLimitIncludesAllNominators() throws {
        let info = try fetch([validator(1, stakes: [100, 50, 1])], maximum: nil)
        XCTAssertEqual(info.baseInfo.minStakeAmongActiveNominators, 1)
        XCTAssertEqual(info.relaychainInfo?.activeNominatorsCount, 3)
    }

    func testVeryLargeStakeRetainsBigIntegerPrecision() throws {
        let large = try XCTUnwrap(BigUInt("123456789012345678901234567890"))
        let validator = EraValidatorInfo(
            accountId: first, exposure: ValidatorExposure(total: large, own: large, others: []),
            prefs: ValidatorPrefs(commission: 0, blocked: false)
        )
        XCTAssertEqual(try fetch([validator]).relaychainInfo?.totalStake, large)
    }

    private func validator(_ id: UInt8, stakes: [UInt32]) throws -> EraValidatorInfo {
        let others = try zip([first, second, third], stakes).map { account, amount in
            try JSONDecoder().decode(IndividualExposure.self, from: JSONSerialization.data(withJSONObject: [
                "who": account.base64EncodedString(), "value": String(amount)
            ]))
        }
        let total = stakes.reduce(BigUInt(10)) { $0 + BigUInt($1) }
        return EraValidatorInfo(
            accountId: Data(repeating: id, count: 32),
            exposure: ValidatorExposure(total: total, own: 10, others: others),
            prefs: ValidatorPrefs(commission: 0, blocked: false)
        )
    }

    private func fetch(_ validators: [EraValidatorInfo], maximum: UInt32? = 2) throws -> NetworkStakingInfo {
        var values = StakingConstantRuntime.defaults
        values[.maxNominatorRewardedPerValidator] = maximum
        return try RelayValidatorMergeFixture().execute(
            RelaychainStakingInfoOperationFactory().networkStakingOperation(
                for: EraValidatorServiceStub(info: EraStakersInfo(activeEra: 7, validators: validators)),
                runtimeService: StakingConstantRuntime(values: values)
            )
        )
    }
}
