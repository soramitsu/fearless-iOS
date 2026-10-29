import XCTest
@testable import fearless

final class ValidatorInfoControllerActionTests: XCTestCase {
    func testAccountRowRoutesAccountOptionsWithoutOpeningStakeDetails() throws {
        let fixture = try ValidatorInfoControllerFixture(); fixture.show()
        try fixture.control(containing: "5Alice").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.accounts, 1)
        XCTAssertEqual(fixture.presenter.totalStakes, 0)
        XCTAssertEqual(fixture.presenter.minimumStakes, 0)
    }

    func testRelayTotalStakeRowRoutesOnlyTotalStakePresentation() throws {
        let fixture = try ValidatorInfoControllerFixture(); fixture.show()
        try fixture.control(containing: "123.000 DOT").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.totalStakes, 1)
        XCTAssertEqual(fixture.presenter.minimumStakes, 0)
        XCTAssertEqual(fixture.presenter.accounts, 0)
    }

    func testMinimumStakeRowRoutesOnlyRewardThresholdPresentation() throws {
        let fixture = try ValidatorInfoControllerFixture(); fixture.show()
        try fixture.control(containing: "5 DOT").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.minimumStakes, 1)
        XCTAssertEqual(fixture.presenter.totalStakes, 0)
    }

    func testParachainTotalStakeRowRoutesDelegationAmounts() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(status: ValidatorInfoControllerFixture.parachain()))
        try fixture.control(containing: "900.000 GLMR").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.totalStakes, 1)
        XCTAssertEqual(fixture.presenter.minimumStakes, 0)
    }

    func testEachIdentityLinkPreservesItsValueAndRoutingTag() throws {
        let fixture = try ValidatorInfoControllerFixture()
        let tags: [ValidatorInfoViewModel.IdentityTag] = [.email, .web, .riot, .twitter]
        let values = ["alice@example.invalid", "https://alice.example.invalid", "@alice:matrix.invalid", "@alice"]
        fixture.show(ValidatorInfoControllerFixture.model(identity: zip(values, tags).map {
            ValidatorInfoControllerFixture.link($0.0, tag: $0.1)
        }))
        for value in values {
            try fixture.control(containing: value).sendActions(for: .touchUpInside)
        }
        XCTAssertEqual(fixture.presenter.identities.count, 4)
        for (index, value) in fixture.presenter.identities.enumerated() {
            guard case let .link(actual, tag) = value else { return XCTFail("Expected a routed link") }
            XCTAssertEqual(actual, values[index]); XCTAssertEqual(tag, tags[index])
        }
    }

    func testEqualIdentityValuesRemainAssociatedWithTheirOwnControls() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(identity: [
            .init(title: "Email row", value: .link("same-value", tag: .email)),
            .init(title: "Website row", value: .link("same-value", tag: .web))
        ]))
        try fixture.control(containing: "Website row").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.identities.count, 1)
        guard case let .link(value, tag) = try XCTUnwrap(fixture.presenter.identities.first) else {
            return XCTFail("Expected website route")
        }
        XCTAssertEqual(value, "same-value"); XCTAssertEqual(tag, .web)
    }

    func testDetachedIdentityControlCannotRouteAfterModelReplacement() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(ValidatorInfoControllerFixture.model(identity: [ValidatorInfoControllerFixture.link("old-link")]))
        let oldControl = try fixture.control(containing: "old-link")
        fixture.show(ValidatorInfoControllerFixture.model(identity: [ValidatorInfoControllerFixture.link("new-link")]))
        oldControl.sendActions(for: .touchUpInside)
        XCTAssertTrue(fixture.presenter.identities.isEmpty)
        try fixture.control(containing: "new-link").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.identities.count, 1)
        guard case let .link(value, _) = try XCTUnwrap(fixture.presenter.identities.first) else {
            return XCTFail("Expected current identity route")
        }
        XCTAssertEqual(value, "new-link")
    }

    func testRepeatedRenderingDoesNotDuplicateCurrentControlTargets() throws {
        let fixture = try ValidatorInfoControllerFixture()
        fixture.show(); fixture.show(); fixture.show()
        try fixture.control(containing: "5Alice").sendActions(for: .touchUpInside)
        try fixture.control(containing: "123.000 DOT").sendActions(for: .touchUpInside)
        try fixture.control(containing: "5 DOT").sendActions(for: .touchUpInside)
        XCTAssertEqual(fixture.presenter.accounts, 1)
        XCTAssertEqual(fixture.presenter.totalStakes, 1)
        XCTAssertEqual(fixture.presenter.minimumStakes, 1)
    }
}
