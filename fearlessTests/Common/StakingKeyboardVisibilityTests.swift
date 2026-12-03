import SoraFoundation
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

final class StakingKeyboardVisibilityTests: XCTestCase {
    func testKeyboardAppearanceScrollsFocusedContentAboveItsInset() throws {
        let view = controller()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.didReceiveStakingState(viewModel: .noStash(viewModel: estimate(), alerts: []))
        view.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(descendants(view.view).compactMap { $0 as? UIScrollView }.first)
        let stack = try XCTUnwrap(descendants(scroll).compactMap { $0 as? UIStackView }.first)
        let content = UIView()
        content.heightAnchor.constraint(equalToConstant: 1800).isActive = true
        stack.addArrangedSubview(content)
        let container = UIView(frame: CGRect(x: 0, y: 1400, width: 200, height: 44))
        let responder = VisibilityResponderStub(frame: CGRect(x: 0, y: 0, width: 200, height: 44))
        responder.responding = true
        container.addSubview(responder)
        content.addSubview(container)
        view.view.layoutIfNeeded()
        scroll.contentOffset = .zero
        view.updateWhileKeyboardFrameChanging(CGRect(x: 0, y: 544, width: 390, height: 300))
        let scrolled = expectation(description: "Keyboard scrolling settles")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let rect = responder.convert(responder.bounds, to: scroll)
            let visibleBottom = scroll.contentOffset.y + scroll.bounds.height - scroll.adjustedContentInset
                .bottom
            XCTAssertLessThanOrEqual(rect.maxY, visibleBottom + 1)
            XCTAssertGreaterThanOrEqual(
                rect.minY,
                scroll.contentOffset.y + scroll.adjustedContentInset.top - 1
            )
            scrolled.fulfill()
        }
        wait(for: [scrolled], timeout: 2)
    }

    func testKeyboardScrollingUsesLocalResponderBounds() throws {
        let view = controller()
        view.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        view.didReceiveStakingState(viewModel: .noStash(viewModel: estimate(), alerts: []))
        view.view.layoutIfNeeded()
        let scroll = try XCTUnwrap(descendants(view.view).compactMap { $0 as? UIScrollView }.first)
        let stack = try XCTUnwrap(descendants(scroll).compactMap { $0 as? UIStackView }.first)
        let content = UIView()
        content.heightAnchor.constraint(equalToConstant: 1800).isActive = true
        stack.addArrangedSubview(content)
        let responder = VisibilityResponderStub(frame: CGRect(x: 0, y: 1400, width: 200, height: 44))
        responder.responding = true
        content.addSubview(responder)
        view.view.layoutIfNeeded()
        scroll.contentOffset = .zero
        view.updateWhileKeyboardFrameChanging(CGRect(x: 0, y: 544, width: 390, height: 300))
        let scrolled = expectation(description: "Responder scrolling settles")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let rect = responder.convert(responder.bounds, to: scroll)
            XCTAssertGreaterThanOrEqual(
                rect.minY,
                scroll.contentOffset.y + scroll.adjustedContentInset.top - 1
            )
            scrolled.fulfill()
        }
        wait(for: [scrolled], timeout: 2)
    }

    private func controller() -> StakingMainViewController {
        let view = StakingMainViewController(nib: R.nib.stakingMainViewController)
        view.uiFactory = UIFactory()
        view.iconGenerator = UniversalIconGenerator()
        view.amountFormatterFactory = AssetBalanceFormatterFactory()
        view.loadViewIfNeeded()
        return view
    }

    private func estimate() -> StakingEstimationViewModel {
        let asset = ChainModelGenerator.generateAssetWithId("0", symbol: "DOT", assetPresicion: 2)
        let chainAsset = ChainAsset(chain: ChainModelGenerator.generate(count: 1)[0], asset: asset)
        return StakingEstimationViewModel(assetBalance: LocalizableResource { _ in
            AssetBalanceViewModel(
                symbol: "DOT",
                balance: "100 DOT",
                fiatBalance: nil,
                price: nil,
                iconViewModel: nil,
                selectable: false
            )
        }, rewardViewModel: nil, assetInfo: chainAsset.assetDisplayInfo, inputLimit: 100, amount: 1)
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}

private final class VisibilityResponderStub: UIView {
    var responding = false
    override var isFirstResponder: Bool {
        responding
    }
}
