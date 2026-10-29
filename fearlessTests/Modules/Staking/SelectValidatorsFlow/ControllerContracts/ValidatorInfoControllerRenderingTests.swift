import XCTest
@testable import fearless

final class ValidatorInfoControllerRenderingTests: XCTestCase {
    func testRelayModelBuildsStakeRewardCommissionAndMinimumRowsTogether() throws {
        let fixture = try ValidatorInfoControllerFixture(); fixture.show()
        for text in ["Alice", "5Alice", "12 / 256", "123.000 DOT", "$456.00", "14.25%", "3.75%", "5 DOT"] {
            XCTAssertTrue(fixture.labels.contains(text), text)
        }
        XCTAssertEqual(fixture.view.title, "Validator Alice")
        XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 8)
    }

    func testRelayWithoutMinimumOmitsOnlyMinimumRewardStakeRow() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(status: ValidatorInfoControllerFixture.relay(minimum: false)))
        XCTAssertFalse(fixture.labels.contains("5 DOT"))
        XCTAssertTrue(fixture.labels.contains("123.000 DOT"))
        XCTAssertTrue(fixture.labels.contains("3.75%"))
        XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 7)
    }

    func testUnelectedValidatorRetainsCommissionButOmitsExposureRows() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(status: .unelected(commission: "9.25%")))
        XCTAssertTrue(fixture.labels.contains("9.25%"))
        XCTAssertFalse(fixture.labels.contains("123.000 DOT"))
        XCTAssertFalse(fixture.labels.contains("12 / 256"))
        XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 4)
    }

    func testUnelectedValidatorWithoutCommissionHasNoInventedFinancialRows() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(status: .unelected(commission: nil)))
        XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 3)
        XCTAssertFalse(fixture.labels.contains("3.75%"))
        XCTAssertTrue(fixture.labels.contains("5Alice"))
    }

    func testParachainModelRendersDistinctBondAmountsAndDelegationCount() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(status: ValidatorInfoControllerFixture.parachain()))
        for text in ["7 / 300", "900.000 GLMR", "$270.00", "8.125%", "2 GLMR", "100 GLMR", "800 GLMR"] {
            XCTAssertTrue(fixture.labels.contains(text), text)
        }
        XCTAssertFalse(fixture.labels.contains("3.75%"))
        XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 9)
    }

    func testReplacingRelayWithParachainRemovesStaleStakeAndMinimumRows() throws {
        let fixture = try ValidatorInfoControllerFixture(); fixture.show()
        let oldRows = fixture.view.rootView.stackView.arrangedSubviews
        fixture.show(ValidatorInfoControllerFixture.model(status: ValidatorInfoControllerFixture.parachain()))
        XCTAssertTrue(oldRows.allSatisfy { $0.superview == nil })
        for oldValue in ["123.000 DOT", "5 DOT", "3.75%", "12 / 256"] {
            XCTAssertFalse(fixture.labels.contains(oldValue), oldValue)
        }
        XCTAssertTrue(fixture.labels.contains("900.000 GLMR"))
    }

    func testIdentityRowsUseControllerLocaleAndKeepTextAndLinkValuesSeparate() throws {
        let fixture = try ValidatorInfoControllerFixture(language: "ja")
        fixture.show(ValidatorInfoControllerFixture.model(identity: [
            .init(title: "Legal name", value: .text("Alice Cooperative")),
            ValidatorInfoControllerFixture.link("https://alice.example.invalid")
        ]))
        for text in ["Legal name", "Alice Cooperative", "https://alice.example.invalid",
                     R.string.localizable.identityTitle(preferredLanguages: ["ja"]),
                     R.string.localizable.commonStaking(preferredLanguages: ["ja"])] {
            XCTAssertTrue(fixture.labels.contains(text), text)
        }
        XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 11)
    }

    func testReplacingIdentityWithEmptyAndNilRemovesPreviousIdentitySection() throws {
        let fixture = try ValidatorInfoControllerFixture()
        let replacements: [[ValidatorInfoViewModel.IdentityItem]?] = [[], nil]
        for replacement in replacements {
            fixture.show(ValidatorInfoControllerFixture.model(identity: [
                ValidatorInfoControllerFixture.link("https://old.example.invalid")
            ]))
            fixture.show(ValidatorInfoControllerFixture.model(identity: replacement))
            XCTAssertFalse(fixture.labels.contains("https://old.example.invalid"))
            XCTAssertFalse(fixture.labels.contains(R.string.localizable.identityTitle(preferredLanguages: ["en"])))
            XCTAssertEqual(fixture.view.rootView.stackView.arrangedSubviews.count, 8)
        }
    }
}
