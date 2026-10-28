import UIKit
import XCTest
@testable import fearless

final class ValidatorInfoLayoutCoverageTests: XCTestCase {
    func testUnnamedAccountUsesAddressAsSingleTitle() {
        let view = ValidatorInfoViewLayout()
        let row = view.addAccountView(for: AccountInfoViewModel(
            title: "Account",
            address: "5Alice",
            name: "",
            icon: nil
        ))
        XCTAssertEqual(row.title, "5Alice")
        XCTAssertNil(row.subtitleLabel)
        XCTAssertEqual(view.stackView.arrangedSubviews.count, 1)
    }

    func testNamedAccountKeepsNameAddressAndIcon() {
        let view = ValidatorInfoViewLayout()
        let icon = UIImage(systemName: "person")
        let row = view.addAccountView(for: AccountInfoViewModel(
            title: "Account",
            address: "5Alice",
            name: "Alice",
            icon: icon
        ))
        XCTAssertEqual(row.title, "Alice")
        XCTAssertEqual(row.subtitle, "5Alice")
        XCTAssertTrue(row.iconImage === icon)
    }

    func testClearRemovesArrangedSubviewsAndAllowsCleanRebuild() {
        let view = ValidatorInfoViewLayout()
        let first = view.addSectionHeader(with: "Old")
        let second = view.addTitleValueView(for: "Balance", value: "10")
        view.clearStackView()
        XCTAssertTrue(view.stackView.arrangedSubviews.isEmpty)
        XCTAssertNil(first.superview)
        XCTAssertNil(second.superview)
        let next = view.addSectionHeader(with: "New")
        XCTAssertEqual(view.stackView.arrangedSubviews.count, 1)
        XCTAssertTrue(view.stackView.arrangedSubviews.first === next)
        view.clearStackView()
        view.clearStackView()
        XCTAssertTrue(view.stackView.arrangedSubviews.isEmpty)
    }

    func testStakingStatusesUseLocalizedLabelsForAllModes() {
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            let scenarios: [(ValidatorInfoViewModel.StakingStatus, String)] = [
                (
                    .elected(exposure: exposure()),
                    R.string.localizable.stakingValidatorStatusElected(preferredLanguages: locale.rLanguages)
                ),
                (
                    .unelected(commission: nil),
                    R.string.localizable.stakingValidatorStatusUnelected(preferredLanguages: locale.rLanguages)
                ),
                (
                    .electedParachain(exposure: parachainExposure()),
                    R.string.localizable.stakingNominatorStatusActive(preferredLanguages: locale.rLanguages)
                )
            ]
            for (status, expected) in scenarios {
                let view = ValidatorInfoViewLayout()
                let row = view.addStakingStatusView(.init(status: status, slashed: false), locale: locale)
                XCTAssertTrue(labels(row).contains(expected))
                XCTAssertFalse(row.isUserInteractionEnabled)
                XCTAssertEqual(view.stackView.arrangedSubviews.count, 1)
            }
        }
    }

    func testUnknownCollatorSlashingDoesNotClaimASlash() {
        let view = ValidatorInfoViewLayout()
        let staking = ValidatorInfoViewModel.Staking(status: .electedParachain(exposure: parachainExposure()), slashed: nil)
        XCTAssertNil(staking.slashed)
        view.addStakingStatusView(staking, locale: locale)
        XCTAssertEqual(view.stackView.arrangedSubviews.count, 1)
        XCTAssertFalse(labels(view)
            .contains(R.string.localizable.stakingValidatorSlashedDesc(preferredLanguages: locale.rLanguages)))
    }

    func testSlashedValidatorAddsWarningAfterStatus() {
        let view = ValidatorInfoViewLayout()
        view.addStakingStatusView(.init(status: .unelected(commission: nil), slashed: true), locale: locale)
        XCTAssertEqual(view.stackView.arrangedSubviews.count, 2)
        XCTAssertTrue(labels(view)
            .contains(R.string.localizable.stakingValidatorSlashedDesc(preferredLanguages: locale.rLanguages)))
    }

    func testNominatorCountAddsOversubscriptionHintOnlyWhenNeeded() {
        for oversubscribed in [false, true] {
            let view = ValidatorInfoViewLayout()
            view.addNominatorsView(exposure(oversubscribed: oversubscribed), locale: locale)
            XCTAssertTrue(labels(view).contains("12 / 16"))
            XCTAssertEqual(view.stackView.arrangedSubviews.count, oversubscribed ? 2 : 1)
        }
    }

    func testUnrewardedOwnNominationUsesPersonalOversubscriptionMessage() {
        let view = ValidatorInfoViewLayout()
        view.addNominatorsView(exposure(oversubscribed: true, rewarded: false), locale: locale)
        XCTAssertTrue(labels(view)
            .contains(R.string.localizable
                .stakingValidatorMyOversubscribedMessage(preferredLanguages: locale.rLanguages)))
    }

    func testRewardedNominationUsesGeneralOversubscriptionMessage() {
        let view = ValidatorInfoViewLayout()
        view.addNominatorsView(exposure(oversubscribed: true, rewarded: true), locale: locale)
        XCTAssertTrue(labels(view)
            .contains(R.string.localizable
                .stakingValidatorOtherOversubscribedMessage(preferredLanguages: locale.rLanguages)))
    }

    func testDelegationCapacityControlsHintWithoutHidingCount() {
        for oversubscribed in [false, true] {
            let view = ValidatorInfoViewLayout()
            view.addDelegationsView(parachainExposure(oversubscribed: oversubscribed), locale: locale)
            XCTAssertTrue(labels(view).contains("10"))
            XCTAssertEqual(view.stackView.arrangedSubviews.count, oversubscribed ? 2 : 1)
        }
    }

    func testBalanceRowsPreserveAmountAndOptionalFiatForBothInteractionStyles() {
        for clickable in [false, true] {
            for price: String? in [nil, "$25"] {
                let view = ValidatorInfoViewLayout()
                let row = view.addBalanceView(
                    title: "Stake",
                    viewModel: BalanceViewModel(amount: "5 DOT", price: price),
                    clickable: clickable
                )
                XCTAssertTrue(labels(row).contains("Stake"))
                XCTAssertTrue(labels(row).contains("5 DOT"))
                XCTAssertEqual(labels(row).contains("$25"), price != nil)
            }
        }
    }

    func testTitleValueAndLinkRowsKeepTheirIndependentValues() {
        let view = ValidatorInfoViewLayout()
        let value = view.addTitleValueView(for: "Commission", value: "5%")
        let link = view.addLinkView(for: "Website", url: "https://example.invalid")
        XCTAssertEqual(value.titleLabel.text, "Commission")
        XCTAssertEqual(value.valueLabel.text, "5%")
        XCTAssertTrue(labels(link).contains("Website"))
        XCTAssertTrue(labels(link).contains("https://example.invalid"))
        XCTAssertEqual(view.stackView.arrangedSubviews.count, 2)
    }

    func testMixedContentStaysWithinCompactScreenWidth() {
        let view = ValidatorInfoViewLayout()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        view.addAccountView(for: .init(title: "Account", address: "5Alice", name: "Alice", icon: nil))
        view.addTitleValueView(for: "Commission", value: "5%")
        view.addBalanceView(title: "Stake", viewModel: BalanceViewModel(amount: "5 DOT", price: "$25"))
        view.addHintView(for: "A longer localized warning that wraps on a compact screen.", icon: nil)
        view.layoutIfNeeded()
        for row in view.stackView.arrangedSubviews {
            let frame = row.convert(row.bounds, to: view)
            XCTAssertGreaterThan(frame.height, 0)
            XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
            XCTAssertLessThanOrEqual(frame.maxX, 320.5)
        }
    }
}

private extension ValidatorInfoLayoutCoverageTests {
    var locale: Locale {
        Locale(identifier: "en")
    }

    func labels(_ view: UIView) -> [String] {
        (view as? UILabel).flatMap(\.text).map { [$0] } ?? view.subviews.flatMap { labels($0) }
    }

    func exposure(oversubscribed: Bool = false, rewarded: Bool? = nil) -> ValidatorInfoViewModel.Exposure {
        .init(
            nominators: "12 / 16",
            myNomination: rewarded.map { .init(isRewarded: $0) },
            totalStake: BalanceViewModel(amount: "5 DOT", price: nil),
            estimatedReward: "10%",
            oversubscribed: oversubscribed,
            comission: "5%",
            minStakeToGetRewards: nil
        )
    }

    func parachainExposure(oversubscribed: Bool = false) -> ValidatorInfoViewModel.ParachainExposure {
        .init(
            delegations: "10",
            totalStake: BalanceViewModel(amount: "5 DOT", price: nil),
            estimatedReward: "10%",
            minimumBond: "1 DOT",
            selfBonded: "2 DOT",
            effectiveAmountBonded: "3 DOT",
            oversubscribed: oversubscribed
        )
    }
}
