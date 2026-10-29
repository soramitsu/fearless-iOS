import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupModelTests: XCTestCase {
    private let locale = Locale(identifier: "en")
    private let metadata = CrowdloanMetadata(
        blockNumber: 100,
        blockDuration: 6000,
        leasingPeriod: 100,
        leasingOffset: 0
    )

    func testSetupModelUsesProjectIdentityAndExactRaisedProgress() throws {
        let fixture = try CrowdloanSetupFixture()
        let model = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(raised: 5000, cap: 10000), displayInfo: fixture.display(),
            metadata: metadata, locale: locale
        )
        XCTAssertEqual(model.title, "Project(PRJ)")
        XCTAssertEqual(model.raisedPercentage, "50%")
        XCTAssertTrue(model.raisedProgress.contains("50"))
        XCTAssertTrue(model.raisedProgress.contains("100"))
        XCTAssertTrue(model.raisedProgress.contains("DOT"))
        XCTAssertNotNil(model.learnMore?.iconViewModel)
        XCTAssertTrue(model.learnMore?.title.contains("Project") == true)
        XCTAssertEqual(fixture.dates.periods, [4])
    }

    func testMissingDisplayInfoUsesParaIdentityWithoutInventingLearnMore() throws {
        let fixture = try CrowdloanSetupFixture()
        let model = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(), displayInfo: nil, metadata: metadata, locale: locale
        )
        XCTAssertEqual(model.title, "2,000")
        XCTAssertNil(model.learnMore)
    }

    func testZeroCapClearsProgressInsteadOfPublishingInvalidPercentage() throws {
        let fixture = try CrowdloanSetupFixture()
        let model = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(raised: 0, cap: 0), displayInfo: nil, metadata: metadata, locale: locale
        )
        XCTAssertTrue(model.raisedPercentage.isEmpty)
        XCTAssertTrue(model.raisedProgress.isEmpty)
    }

    func testUnavailableLeaseDateClearsBothLeaseFieldsAndLaterResultRecovers() throws {
        let fixture = try CrowdloanSetupFixture()
        let expected = fixture.dates.interval
        fixture.dates.interval = nil
        let missing = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(), displayInfo: nil, metadata: metadata, locale: locale
        )
        XCTAssertTrue(missing.leasingPeriod.isEmpty)
        XCTAssertTrue(missing.leasingCompletionDate.isEmpty)
        fixture.dates.interval = expected
        let recovered = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(), displayInfo: nil, metadata: metadata, locale: locale
        )
        XCTAssertEqual(
            recovered.leasingPeriod,
            R.string.localizable.commonDaysFormat(format: 2, preferredLanguages: ["en"])
        )
        XCTAssertFalse(recovered.leasingCompletionDate.isEmpty)
    }

    func testSubdayLeaseAndExpiredFundStillProduceFiniteReadableTime() throws {
        let fixture = try CrowdloanSetupFixture()
        fixture.dates.interval = LeasingTimeInterval(
            duration: 3600,
            tillDate: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let before = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(), displayInfo: nil, metadata: metadata, locale: locale
        )
        let ended = CrowdloanMetadata(
            blockNumber: 250,
            blockDuration: 6000,
            leasingPeriod: 100,
            leasingOffset: 0
        )
        let after = fixture.models.createContributionSetupViewModel(
            from: try fixture.fund(), displayInfo: nil, metadata: ended, locale: locale
        )
        XCTAssertEqual(before.leasingPeriod, "01:00:00")
        XCTAssertEqual(before.remainedTime, "00:10:00")
        XCTAssertEqual(after.remainedTime, "00:00:00")
        XCTAssertNotEqual(before.remainedTime, after.remainedTime)
        XCTAssertFalse(after.remainedTime.contains("-"))
    }

    func testRewardAndBonusMultiplyTheirDistinctRatesAndAbsentRewardRateStaysUnknown() throws {
        let fixture = try CrowdloanSetupFixture()
        let reward = try XCTUnwrap(fixture.models.createEstimatedRewardViewModel(
            inputAmount: 10,
            displayInfo: fixture.display(),
            locale: locale
        ))
        let bonus = try XCTUnwrap(fixture.models.createAdditionalBonusViewModel(
            inputAmount: 10,
            displayInfo: fixture.display(),
            bonusRate: 0.1,
            locale: locale
        ))
        XCTAssertTrue(reward.contains("20"))
        XCTAssertTrue(reward.contains("PRJ"))
        XCTAssertTrue(bonus.contains("2"))
        XCTAssertTrue(bonus.contains("PRJ"))
        XCTAssertNotEqual(bonus, reward)
        XCTAssertNil(fixture.models.createEstimatedRewardViewModel(
            inputAmount: 10,
            displayInfo: fixture.display(rate: nil),
            locale: locale
        ))
        XCTAssertNil(fixture.models.createAdditionalBonusViewModel(
            inputAmount: 10,
            displayInfo: fixture.display(rate: nil),
            bonusRate: 0.1,
            locale: locale
        ))
    }

    func testMissingBonusUsesLocalizedPromptAndZeroBonusRemainsAnExplicitEstimate() throws {
        let fixture = try CrowdloanSetupFixture()
        let prompt = fixture.models.createAdditionalBonusViewModel(
            inputAmount: 10,
            displayInfo: fixture.display(),
            bonusRate: nil,
            locale: locale
        )
        XCTAssertEqual(prompt, R.string.localizable.crowdloanEmptyBonusTitle(preferredLanguages: ["en"]))
        let zero = try XCTUnwrap(fixture.models.createAdditionalBonusViewModel(
            inputAmount: 10,
            displayInfo: fixture.display(),
            bonusRate: 0,
            locale: locale
        ))
        XCTAssertTrue(zero.contains("0"))
        XCTAssertTrue(zero.contains("PRJ"))
        XCTAssertNotEqual(prompt, zero)
    }
}
