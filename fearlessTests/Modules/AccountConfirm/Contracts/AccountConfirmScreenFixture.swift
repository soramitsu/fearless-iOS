import SoraFoundation
import SoraUI
import UIKit
import XCTest
@testable import fearless

@MainActor
struct AccountConfirmScreenFixture {
    let view: AccountConfirmViewController
    let output: AccountConfirmScreenOutput
    let locale: LocalizationManager

    init(skip: Bool = false, initialWords: [String]? = nil, load: Bool = true) throws {
        let output = AccountConfirmScreenOutput()
        output.initialWords = initialWords
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        let view = AccountConfirmViewController(nib: R.nib.accountConfirmViewController)
        view.presenter = output
        view.localizationManager = locale
        view.nextButtonTitle = LocalizableResource { "Proceed \($0.languageCode ?? "unknown")" }
        if skip {
            view.skipButtonTitle = LocalizableResource { "Skip \($0.languageCode ?? "unknown")" }
        }
        view.wordTransitionAnimation = BlockViewAnimator(duration: 0)
        view.retryAnimation = TransitionAnimator(type: .fade, duration: 0)
        view.wrongSequenceAnimation = ShakeAnimator(duration: 0)
        self.view = view
        self.output = output
        self.locale = locale
        if load {
            view.loadViewIfNeeded()
            layout()
        }
    }

    func layout() {
        view.view.frame = UIScreen.main.bounds
        view.view.setNeedsLayout()
        view.view.layoutIfNeeded()
    }

    func show(_ words: [String]) {
        view.didReceive(words: words, afterConfirmationFail: false)
        layout()
    }

    func descendants<T: UIView>(_: T.Type) -> [T] {
        func collect(_ node: UIView) -> [UIView] {
            [node] + node.subviews.flatMap(collect)
        }
        return collect(view.view).compactMap { $0 as? T }
    }

    var wordButtons: [RoundedButton] { descendants(RoundedButton.self) }
    var displayedWords: [String] { wordButtons.compactMap { $0.imageWithTitleView?.title } }

    func buttons(count expectedCount: Int) throws -> [RoundedButton] {
        let buttons = wordButtons
        return try XCTUnwrap(
            buttons.count == expectedCount ? buttons : nil,
            "Expected \(expectedCount) word controls, received \(buttons.count)"
        )
    }

    func action(_ selector: String) throws -> TriangularedButton {
        try XCTUnwrap(descendants(TriangularedButton.self).first {
            $0.actions(forTarget: view, forControlEvent: .touchUpInside)?.contains(selector) == true
        })
    }

    func select(_ button: RoundedButton) {
        button.sendActions(for: .touchUpInside)
        layout()
    }
}

final class AccountConfirmScreenOutput: AccountConfirmPresenterProtocol {
    weak var loadedView: AccountConfirmViewProtocol?
    var initialWords: [String]?
    var loads = 0
    var resets = 0
    var skips = 0
    var confirmations: [[String]] = []

    func didLoad(view: AccountConfirmViewProtocol) {
        loads += 1
        loadedView = view
        if let initialWords {
            view.didReceive(words: initialWords, afterConfirmationFail: false)
        }
    }

    func requestWords() { resets += 1 }
    func confirm(words: [String]) { confirmations.append(words) }
    func skip() { skips += 1 }
}
