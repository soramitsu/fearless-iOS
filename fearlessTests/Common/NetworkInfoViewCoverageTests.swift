import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class NetworkInfoViewCoverageTests: XCTestCase {
    func testTypedDataRecoversWhenLoadingStartedCollapsedWithoutASkeleton() {
        let view = NetworkInfoView()
        view.setExpanded(false, animated: false)
        view.bind(viewModel: nil)
        view.bind(viewModel: typedRow())
        XCTAssertEqual(units(view).count, 2)
        XCTAssertTrue(units(view).allSatisfy { $0.alpha == 1 })
    }

    func testExpandedEmptyCustomRebindPreservesLoadingRows() {
        let view = NetworkInfoView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        view.layoutIfNeeded()
        view.bind(viewModels: [])
        view.layoutIfNeeded()
        let initialHeight = view.networkInfoContainer.bounds.height
        XCTAssertEqual(units(view).count, 4)
        XCTAssertGreaterThan(initialHeight, 0)
        view.bind(viewModels: [])
        view.layoutIfNeeded()
        XCTAssertEqual(units(view).count, 4)
        XCTAssertEqual(view.networkInfoContainer.bounds.height, initialHeight)
    }

    func testExpandedEmptyCustomLocaleChangePreservesLoadingRows() {
        let view = NetworkInfoView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        view.layoutIfNeeded()
        view.bind(viewModels: [])
        view.layoutIfNeeded()
        let initialHeight = view.networkInfoContainer.bounds.height
        view.locale = Locale(identifier: "ja")
        view.layoutIfNeeded()
        XCTAssertEqual(units(view).count, 4)
        XCTAssertEqual(view.networkInfoContainer.bounds.height, initialHeight)
    }

    func testNetworkTitleUpdatesForChainAndLocale() {
        let view = NetworkInfoView()
        view.bind(chainName: "Polkadot")
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            view.locale = locale
            XCTAssertEqual(
                view.titleControl.titleLabel.text,
                R.string.localizable.stakingMainNetworkTitle(
                    "Polkadot",
                    preferredLanguages: locale.rLanguages
                )
            )
        }
        view.bind(chainName: "Kusama")
        XCTAssertTrue(view.titleControl.titleLabel.text?.contains("Kusama") == true)
    }

    func testCustomRowsReevaluateLocalizedValuesAfterLocaleChange() {
        let view = NetworkInfoView()
        view.locale = Locale(identifier: "en")
        view.bind(viewModels: [customRow()])
        XCTAssertTrue(labels(view).contains("value-en"))
        view.locale = Locale(identifier: "ja")
        XCTAssertTrue(labels(view).contains("value-ja"))
        XCTAssertFalse(labels(view).contains("value-en"))
    }

    func testCustomRowsReplaceTypedRowsAcrossLocaleChanges() {
        let view = NetworkInfoView()
        view.bind(viewModel: typedRow())
        view.bind(viewModels: [customRow()])
        view.locale = Locale(identifier: "ja")
        XCTAssertTrue(labels(view).contains("value-ja"))
        XCTAssertFalse(labels(view).contains("10 DOT"))
    }

    func testTypedRowsReplaceCustomRowsAndOmitUnavailableValues() {
        let view = NetworkInfoView()
        view.bind(viewModels: [customRow()])
        view.bind(viewModel: typedRow())
        XCTAssertTrue(labels(view).contains("10 DOT"))
        XCTAssertTrue(labels(view).contains("$30"))
        XCTAssertFalse(labels(view).contains { $0.hasPrefix("value-") })
        XCTAssertEqual(units(view).count, 2)
    }

    func testTypedFullModelDisplaysEveryNetworkValue() {
        let view = NetworkInfoView()
        view.bind(viewModel: LocalizableResource { _ in
            NetworkStakingInfoViewModel(
                totalStake: BalanceViewModel(amount: "100 DOT", price: "$300"),
                minimalStake: BalanceViewModel(amount: "5 DOT", price: "$15"),
                activeNominators: "120",
                lockUpPeriod: "28 days"
            )
        })
        XCTAssertEqual(units(view).count, 4)
        for expected in ["100 DOT", "$300", "5 DOT", "$15", "120", "28 days"] {
            XCTAssertTrue(labels(view).contains(expected), expected)
        }
    }

    func testExpansionOnlyNotifiesWhenItsStateChanges() {
        let view = NetworkInfoView()
        let delegate = NetworkInfoDelegateSpy()
        view.delegate = delegate
        XCTAssertTrue(view.expanded)
        view.setExpanded(true, animated: false)
        XCTAssertTrue(delegate.changes.isEmpty)
        view.setExpanded(false, animated: false)
        XCTAssertEqual(view.networkInfoContainer.alpha, 0)
        view.setExpanded(false, animated: false)
        view.setExpanded(true, animated: false)
        XCTAssertEqual(delegate.changes, [false, true])
        XCTAssertEqual(view.networkInfoContainer.alpha, 1)
    }

    func testRepeatedBindingDoesNotAccumulateRows() {
        let view = NetworkInfoView()
        for _ in 0 ..< 3 {
            view.bind(viewModels: [customRow(), customRow()])
            XCTAssertEqual(units(view).count, 2)
            view.bind(viewModel: typedRow())
            XCTAssertEqual(units(view).count, 2)
        }
    }

    func testExpandedLoadingSurvivesResizeThenRestoresVisibleData() {
        let view = NetworkInfoView()
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        view.layoutIfNeeded()
        view.startLoading()
        view.didAppearSkeleton()
        XCTAssertEqual(units(view).count, 4)
        XCTAssertTrue(units(view).allSatisfy { $0.alpha == 0 })
        view.frame.size.height = 480
        view.layoutIfNeeded()
        view.didUpdateSkeletonLayout()
        view.didDisappearSkeleton()
        view.bind(viewModel: typedRow())
        XCTAssertEqual(units(view).count, 2)
        XCTAssertTrue(units(view).allSatisfy { $0.alpha == 1 })
    }

    func testLoadingAndRecoveryReplacesPlaceholdersWithCurrentRows() {
        let view = NetworkInfoView()
        view.setExpanded(false, animated: false)
        view.bind(viewModel: typedRow())
        view.bind(viewModel: nil)
        XCTAssertEqual(units(view).count, 4)
        view.bind(viewModels: [customRow()])
        XCTAssertEqual(units(view).count, 1)
        XCTAssertEqual(units(view).first?.alpha, 1)
        view.didAppearSkeleton()
        view.didUpdateSkeletonLayout()
        view.didDisappearSkeleton()
    }
}

private extension NetworkInfoViewCoverageTests {
    func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    func labels(_ view: UIView) -> [String] {
        descendants(view).compactMap { ($0 as? UILabel)?.text }
    }

    func units(_ view: UIView) -> [StakingUnitInfoView] {
        descendants(view).compactMap { $0 as? StakingUnitInfoView }
    }

    func customRow() -> LocalizableResource<NetworkInfoContentViewModel> {
        LocalizableResource { locale in
            NetworkInfoContentViewModel(
                title: "title-\(locale.identifier)",
                value: "value-\(locale.identifier)",
                details: nil
            )
        }
    }

    func typedRow() -> LocalizableResource<NetworkStakingInfoViewModelProtocol> {
        LocalizableResource { _ in
            NetworkStakingInfoViewModel(
                totalStake: BalanceViewModel(amount: "10 DOT", price: "$30"),
                minimalStake: nil,
                activeNominators: "5",
                lockUpPeriod: nil
            )
        }
    }
}

private final class NetworkInfoDelegateSpy: NetworkInfoViewDelegate {
    var changes: [Bool] = []
    func animateAlongsideWithInfo(view _: NetworkInfoView) {}
    func didChangeExpansion(isExpanded: Bool, view _: NetworkInfoView) {
        changes.append(isExpanded)
    }
}
