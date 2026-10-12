import XCTest
@testable import fearless
import SoraKeystore
import Cuckoo
import IrohaCrypto
import RobinHood
import SoraFoundation
import UIKit
import SoraUI

class AccountConfirmTests: XCTestCase {

    func testEventCenterRemovalFromObserverDeinitDoesNotRetainObserver() {
        let syncQueue = DispatchQueue(label: "co.jp.soramitsu.fearless.tests.event-center")
        let eventCenter = EventCenter(syncQueue: syncQueue)
        weak var weakObserver: DeinitRemovingEventVisitor?

        autoreleasepool {
            var observer: DeinitRemovingEventVisitor? = DeinitRemovingEventVisitor(eventCenter: eventCenter)
            weakObserver = observer
            eventCenter.add(observer: observer!, dispatchIn: .main)
            syncQueue.sync {}

            observer = nil
        }

        XCTAssertNil(weakObserver)
        syncQueue.sync {}
    }

    func testBitcoinPhraseConfirmationPersistsBothAccountsUnderWalletRoot() throws {
        let storageFacade = UserDataStorageTestFacade()
        let settings = SelectedWalletSettings(
            storageFacade: storageFacade,
            operationQueue: OperationQueue()
        )
        let mnemonic = try IRMnemonicCreator().mnemonic(
            fromList: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        )
        let identityOperation = MetaAccountOperationFactory(keystore: InMemoryKeychain())
            .newMetaAccountOperation(
                request: MetaAccountImportMnemonicRequest(
                    mnemonic: mnemonic,
                    username: "Universal wallet",
                    substrateDerivationPath: "",
                    ethereumDerivationPath: DerivationPathConstants.defaultEthereum,
                    cryptoType: .sr25519,
                    defaultChainId: nil
                ),
                isBackuped: true
            )
        identityOperation.start()
        let wallet = try identityOperation.extractResultData(
            throwing: BaseOperationError.parentOperationCancelled
        ).replacingChainAccounts([])
        let keychain = InMemoryKeychain()
        let request = ChainAccountImportMnemonicRequest(
            mnemonic: mnemonic,
            username: wallet.name,
            derivationPath: "",
            cryptoType: .sr25519,
            isEthereum: false,
            meta: wallet,
            chainId: UniversalWalletRegistry.bitcoinMainnet.chainId
        )
        let repository = AccountRepositoryFactory(storageFacade: storageFacade)
            .createMetaAccountRepository(for: nil, sortDescriptors: [])
        let eventCenter = MockEventCenterProtocol()
        let interactor = AccountConfirmInteractor(
            flow: .chain(request),
            accountOperationFactory: MetaAccountOperationFactory(keystore: keychain),
            accountRepository: AnyDataProviderRepository(repository),
            settings: settings,
            operationManager: OperationManager(),
            eventCenter: eventCenter
        )
        let presenter = MockAccountConfirmInteractorOutputProtocol()
        interactor.presenter = presenter
        let completion = expectation(description: "Bitcoin account persisted")
        completion.assertForOverFulfill = true
        var completionCount = 0
        var selectedAccountChangedCount = 0

        stub(presenter) { stub in
            when(stub.didCompleteConfirmation()).then {
                completionCount += 1
                completion.fulfill()
            }
            when(stub.didReceive(error: any(Error.self))).then { error in
                XCTFail("Unexpected Bitcoin account creation error: \(error)")
                completion.fulfill()
            }
        }
        stub(eventCenter) { stub in
            stub.notify(with: any()).then { event in
                if event is SelectedAccountChanged {
                    selectedAccountChangedCount += 1
                }
            }
        }

        interactor.confirm(words: mnemonic.allWords())
        interactor.confirm(words: mnemonic.allWords())

        wait(for: [completion], timeout: 10)
        XCTAssertEqual(completionCount, 1)
        XCTAssertEqual(selectedAccountChangedCount, 1)
        let updatedWallet = try XCTUnwrap(settings.value)
        let bitcoinAccount = try XCTUnwrap(
            updatedWallet.chainAccounts.first(where: {
                UniversalWalletChainAccountSupport.isValidBitcoinAccount($0)
            })
        )

        XCTAssertTrue(
            try keychain.checkKey(
                for: KeystoreTagV2.entropyTagForMetaId(wallet.metaId)
            )
        )
        XCTAssertFalse(
            try keychain.checkKey(
                for: KeystoreTagV2.entropyTagForMetaId(
                    wallet.metaId,
                    accountId: bitcoinAccount.accountId
                )
            )
        )
        XCTAssertTrue(
            UniversalWalletChainAccountSupport.hasValidDedicatedAccount(
                in: updatedWallet,
                for: UniversalWalletRegistry.taira.chainId
            )
        )
        XCTAssertEqual(
            try KeychainUniversalWalletMnemonicProvider(keystore: keychain)
                .mnemonic(
                    for: updatedWallet,
                    chain: UniversalWalletRegistry.bitcoinMainnetChainModel
                ),
            mnemonic.toString()
        )
    }

    func testMnemonicConfirm() throws {
        // given

        let view = MockAccountConfirmViewProtocol()
        let wireframe = MockAccountConfirmWireframeProtocol()

        let storageFacade = UserDataStorageTestFacade()

        let settings = SelectedWalletSettings(
            storageFacade: storageFacade,
            operationQueue: OperationQueue()
        )
        let keychain = InMemoryKeychain()

        let mnemonicWords = "great fog follow obtain oyster raw patient extend use mirror fix balance blame sudden vessel"

        let mnemonic = try IRMnemonicCreator().mnemonic(fromList: mnemonicWords)
        
        let newAccountRequest = MetaAccountImportMnemonicRequest(
            mnemonic: mnemonic,
            username: "myusername",
            substrateDerivationPath: "",
            ethereumDerivationPath: DerivationPathConstants.defaultEthereum,
            cryptoType: .sr25519,
            defaultChainId: nil
        )

        let accountOperationFactory = MetaAccountOperationFactory(keystore: keychain)

        let repository = AccountRepositoryFactory(storageFacade: storageFacade)
            .createMetaAccountRepository(for: nil, sortDescriptors: [])

        let eventCenter = MockEventCenterProtocol()

        let flow: AccountConfirmFlow = .wallet(newAccountRequest)
        let interactor = AccountConfirmInteractor(flow: flow,
                                                  accountOperationFactory: accountOperationFactory,
                                                  accountRepository: AnyDataProviderRepository(repository),
                                                  settings: settings,
                                                  operationManager: OperationManager(),
                                                  eventCenter: eventCenter)

        let presenter = AccountConfirmPresenter(interactor: interactor,
                                                wireframe: wireframe,
                                                localizationManager: LocalizationManager.shared)
        interactor.presenter = presenter

        let setupExpectation = XCTestExpectation()

        stub(view) { stub in
            when(stub.controller.get).thenReturn(UIViewController())

            when(stub.didReceive(words: any([String].self), afterConfirmationFail: any(Bool.self))).then { _ in
                setupExpectation.fulfill()
            }
        }

        let expectation = XCTestExpectation()

        stub(wireframe) { stub in
            when(stub.proceed(from: any(AccountConfirmViewProtocol?.self),
                               flow: any(AccountConfirmFlow?.self))).then { _ in
                expectation.fulfill()
            }
        }

        let completeExpectation = XCTestExpectation()

        stub(eventCenter) { stub in
            stub.notify(with: any()).then { event in
                if event is SelectedAccountChanged {
                    completeExpectation.fulfill()
                }
            }
        }

        // when

        presenter.didLoad(view: view)

        wait(for: [setupExpectation], timeout: Constants.defaultExpectationDuration)

        presenter.confirm(words: mnemonic.allWords())

        // then

        wait(for: [expectation, completeExpectation], timeout: 10)

        guard let selectedAccount = settings.value else {
            XCTFail("Unexpected empty account")
            return
        }

        XCTAssertEqual(selectedAccount.name, newAccountRequest.username)

        let metaId = selectedAccount.metaId

        XCTAssertTrue(try keychain.checkKey(for: KeystoreTagV2.entropyTagForMetaId(metaId)))

        XCTAssertFalse(try keychain.checkKey(for: KeystoreTagV2.substrateDerivationTagForMetaId(metaId)))
        XCTAssertTrue(try keychain.checkKey(for: KeystoreTagV2.ethereumDerivationTagForMetaId(metaId)))

        XCTAssertTrue(try keychain.checkKey(for: KeystoreTagV2.substrateSecretKeyTagForMetaId(metaId)))
        XCTAssertTrue(try keychain.checkKey(for: KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId)))

        XCTAssertTrue(try keychain.checkKey(for: KeystoreTagV2.substrateSeedTagForMetaId(metaId)))
        XCTAssertTrue(try keychain.checkKey(for: KeystoreTagV2.ethereumSeedTagForMetaId(metaId)))

        let appOwnedAccounts = selectedAccount.chainAccounts.filter {
            UniversalWalletChainAccountSupport.chainId(
                $0.chainId,
                matches: UniversalWalletRegistry.bitcoinMainnet.chainId
            ) || UniversalWalletChainAccountSupport.chainId(
                $0.chainId,
                matches: UniversalWalletRegistry.taira.chainId
            )
        }
        XCTAssertEqual(appOwnedAccounts.count, 2)
        for account in appOwnedAccounts {
            XCTAssertFalse(
                try keychain.checkKey(
                    for: KeystoreTagV2.entropyTagForMetaId(
                        metaId,
                        accountId: account.accountId
                    )
                )
            )
        }
    }
}

private final class DeinitRemovingEventVisitor: EventVisitorProtocol {
    private let eventCenter: EventCenterProtocol

    init(eventCenter: EventCenterProtocol) {
        self.eventCenter = eventCenter
    }

    deinit {
        eventCenter.remove(observer: self)
    }
}

@MainActor
final class AccountConfirmPresentationTests: XCTestCase {
    private let languages = ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"]
    private let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraExtraExtraLarge]

    private final class Presenter: AccountConfirmPresenterProtocol {
        weak var view: AccountConfirmViewProtocol?
        var loaded = 0
        var resets = 0
        var skips = 0
        var confirmed: [[String]] = []
        var resetWords: [String] = []
        func didLoad(view: AccountConfirmViewProtocol) { self.view = view; loaded += 1 }
        func requestWords() { resets += 1; view?.didReceive(words: resetWords, afterConfirmationFail: false) }
        func confirm(words: [String]) { confirmed.append(words) }
        func skip() { skips += 1 }
    }

    func testConfirmationBaselineAllLocalesAndTypeSizes() async throws {
        for language in languages {
            for category in categories {
                let localization = try XCTUnwrap(LocalizationManager(localization: language))
                let presenter = Presenter()
                let controller = makeController(presenter, localization: localization, skip: true)
                let window = try show(controller, category: category)
                defer { close(window) }
                let words = fixtures("fixture", count: 24)
                controller.didReceive(words: words, afterConfirmationFail: false)
                await settle(window)
                let buttons = wordButtons(controller)
                XCTAssertEqual(buttons.compactMap { $0.imageWithTitleView?.title }, words)
                XCTAssertEqual(presenter.loaded, 1)
                let name = language + "-" + category.rawValue
                capture(window, name: name + "-top")
                if FWAppearance.accountConfirmRestyled { assertWordLayout(buttons) }
                for button in buttons {
                    let expectedFont = FWAppearance.accountConfirmRestyled
                        ? UIFont.fw(
                            .phraseWord,
                            locale: localization.selectedLocale,
                            compatibleWith: button.traitCollection
                        )
                        : UIFont.p1Paragraph
                    XCTAssertEqual(
                        button.imageWithTitleView?.titleFont?.pointSize ?? 0,
                        expectedFont.pointSize,
                        accuracy: 0.1
                    )
                }
                let scroll = try scrollView(controller)
                scroll.setContentOffset(
                    CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)),
                    animated: false
                )
                await settle(window)
                capture(window, name: name + "-pending")
                let next = try nextButton(controller, locale: localization.selectedLocale)
                XCTAssertFalse(next.isEnabled)
                XCTAssertFalse(next.accessibilityActivate())
                for (index, action) in descendants(controller.view).compactMap({ $0 as? TriangularedButton })
                    .enumerated()
                {
                    if FWAppearance.accountConfirmRestyled {
                        assertVisibleLabelsFit(action)
                        XCTAssertGreaterThanOrEqual(action.bounds.height, 44)
                    }
                    await reveal(action, in: window, scroll: nil)
                    capture(window, name: name + "-action-\(index)")
                }
                for button in buttons.prefix(3) { await activate(button, in: window, scroll: scroll) }
                scroll.setContentOffset(.zero, animated: false)
                await settle(window)
                capture(window, name: name + "-selected")
                let skip = try XCTUnwrap(
                    descendants(controller.view).compactMap { $0 as? TriangularedButton }
                        .first { $0 !== next }
                )
                await activate(skip, in: window, scroll: nil)
                XCTAssertEqual(presenter.skips, 1)
                XCTAssertTrue(presenter.confirmed.isEmpty)
            }
        }
    }

    func testSelectionOrderDeselectResetAndRetryPreserveCallbacks() async throws {
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let presenter = Presenter()
        let controller = makeController(presenter, localization: localization, skip: false)
        let window = try show(controller, category: .large)
        defer { close(window) }
        let words = fixtures("fixture", count: 12)
        controller.didReceive(words: words, afterConfirmationFail: false)
        await settle(window)
        let scroll = try scrollView(controller)
        let next = try nextButton(controller, locale: localization.selectedLocale)
        let buttons = wordButtons(controller)
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? TriangularedButton }.count, 1)
        let order = [11] + Array(0 ..< 11)
        for index in order { await activate(buttons[index], in: window, scroll: scroll) }
        XCTAssertTrue(next.isEnabled)
        await activate(buttons[3], in: window, scroll: scroll)
        XCTAssertFalse(next.isEnabled)
        await activate(buttons[3], in: window, scroll: scroll)
        XCTAssertTrue(next.isEnabled)
        capture(window, name: "all-selected-reordered")
        await activate(next, in: window, scroll: nil)
        let expected = order.filter { $0 != 3 }.map { words[$0] } + [words[3]]
        XCTAssertEqual(presenter.confirmed, [expected])
        presenter.resetWords = fixtures("reset", count: 12)
        let retry = try XCTUnwrap(controller.navigationItem.rightBarButtonItem?.customView as? UIButton)
        await activate(retry, in: window, scroll: nil)
        await settle(window)
        XCTAssertEqual(presenter.resets, 1)
        XCTAssertEqual(wordButtons(controller).compactMap { $0.imageWithTitleView?.title }, presenter.resetWords)
        XCTAssertFalse(next.isEnabled)
        let retryWords = fixtures("retry", count: 12)
        controller.didReceive(words: retryWords, afterConfirmationFail: true)
        await settle(window)
        XCTAssertEqual(wordButtons(controller).compactMap { $0.imageWithTitleView?.title }, retryWords)
        XCTAssertFalse(next.isEnabled)
        XCTAssertEqual(presenter.confirmed, [expected])
        capture(window, name: "after-failed-confirmation-rebind")
        controller.didReceive(words: [], afterConfirmationFail: false)
        await settle(window)
        XCTAssertTrue(wordButtons(controller).isEmpty)
        XCTAssertFalse(next.isEnabled)
        XCTAssertFalse(next.accessibilityActivate())
        capture(window, name: "empty-rebind")
    }

    func testLiveLocaleTypeAndWidthPreserveSelection() async throws {
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let presenter = Presenter()
        let controller = makeController(presenter, localization: localization, skip: true)
        let window = try show(controller, category: .large)
        defer { close(window) }
        let words = fixtures("fixture", count: 12)
        controller.didReceive(words: words, afterConfirmationFail: false)
        await settle(window)
        let buttons = wordButtons(controller)
        let scroll = try scrollView(controller)
        for button in buttons.prefix(2) { await activate(button, in: window, scroll: scroll) }
        localization.selectedLocalization = "ja"
        if #available(iOS 17.0, *) {
            window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        }
        controller.applyLocalization()
        await settle(window)
        XCTAssertEqual(presenter.loaded, 1)
        XCTAssertEqual(wordButtons(controller), buttons)
        for button in buttons {
            XCTAssertEqual(
                button.imageWithTitleView?.titleFont?.pointSize ?? 0,
                UIFont.fw(.phraseWord, locale: localization.selectedLocale, compatibleWith: button.traitCollection)
                    .pointSize,
                accuracy: 0.1
            )
        }
        let next = try nextButton(controller, locale: localization.selectedLocale)
        XCTAssertFalse(next.isEnabled)
        XCTAssertEqual(
            controller.navigationItem.rightBarButtonItem?.customView?.accessibilityLabel,
            R.string.localizable.commonReset(preferredLanguages: ["ja"])
        )
        for width: CGFloat in [640, 320] {
            window.frame.size.width = width
            window.setNeedsLayout()
            await settle(window)
            assertWordLayout(buttons)
            capture(window, name: "live-ja-AX5-width-\(Int(width))")
        }
        await activate(buttons[0], in: window, scroll: scroll)
        XCTAssertFalse(next.isEnabled)
        let initialWordFont = try XCTUnwrap(buttons.first?.imageWithTitleView?.titleFont)
        if #available(iOS 17.0, *) { window.traitOverrides.legibilityWeight = .bold }
        await settle(window)
        let initialTraits = try XCTUnwrap(initialWordFont.fontDescriptor
            .object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])
        let initialWeight = try XCTUnwrap(initialTraits[.weight] as? NSNumber).doubleValue
        // iOS 18 resolves a later reference font differently from the font applied during trait change.
        // Assert the visible Bold Text contract and its reversal, rather than that later font's name.
        for button in buttons {
            let font = try XCTUnwrap(button.imageWithTitleView?.titleFont)
            let traits = try XCTUnwrap(font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])
            XCTAssertEqual(button.traitCollection.legibilityWeight, .bold)
            XCTAssertGreaterThan(try XCTUnwrap(traits[.weight] as? NSNumber).doubleValue, initialWeight)
            XCTAssertEqual(font.pointSize, initialWordFont.pointSize, accuracy: 0.1)
        }
        assertWordLayout(buttons)
        capture(window, name: "live-ja-AX5-bold-after-deselect")
        if #available(iOS 17.0, *) { window.traitOverrides.legibilityWeight = .regular }
        await settle(window)
        for button in buttons { XCTAssertEqual(button.imageWithTitleView?.titleFont, initialWordFont) }
        assertWordLayout(buttons)
        capture(window, name: "live-ja-AX5-regular-restored")
        await activate(buttons[0], in: window, scroll: scroll)
        for button in buttons.dropFirst(2) { await activate(button, in: window, scroll: scroll) }
        XCTAssertTrue(next.isEnabled)
        await activate(next, in: window, scroll: nil)
        XCTAssertEqual(presenter.confirmed, [[words[1], words[0]] + Array(words.dropFirst(2))])
    }

    func testOversizedSyntheticWordDoesNotHideFollowingChoices() async throws {
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let controller = makeController(Presenter(), localization: localization, skip: false)
        let window = try show(controller, category: .accessibilityExtraExtraExtraLarge)
        defer { close(window) }
        let words = ["fixture01", String(repeating: "synthetic", count: 8), "fixture03"]
        controller.didReceive(words: words, afterConfirmationFail: false)
        await settle(window)
        let buttons = wordButtons(controller)
        XCTAssertEqual(buttons.compactMap { $0.imageWithTitleView?.title }, words)
        assertWordLayout(buttons)
        let scroll = try scrollView(controller)
        let wordFrame = buttons[1].convert(buttons[1].bounds, to: scroll)
        let maximumOffset = max(0, scroll.contentSize.height - scroll.bounds.height)
        for (index, offset) in [wordFrame.minY, wordFrame.midY - scroll.bounds.height / 2, maximumOffset].enumerated() {
            scroll.setContentOffset(CGPoint(x: 0, y: min(maximumOffset, max(0, offset))), animated: false)
            await settle(window)
            capture(window, name: "oversized-synthetic-word-\(index)")
        }
    }

    func testDuplicateWordIdentityAndAccessibleActivationKeepExactOrder() async throws {
        let localization = try XCTUnwrap(LocalizationManager(localization: "en"))
        let presenter = Presenter()
        let controller = makeController(presenter, localization: localization, skip: false)
        let window = try show(controller, category: .large)
        defer { close(window) }
        let words = ["fixtureRepeat", "fixtureRepeat", "fixtureOther"]
        controller.didReceive(words: words, afterConfirmationFail: false)
        await settle(window)
        let buttons = wordButtons(controller)
        let next = try nextButton(controller, locale: localization.selectedLocale)
        XCTAssertEqual(buttons.map(\.accessibilityLabel), words.map { Optional($0) })
        XCTAssertTrue(buttons.allSatisfy { $0.accessibilityTraits.contains(.button) })
        buttons[0].isEnabled = false
        XCTAssertFalse(buttons[0].accessibilityActivate())
        buttons[0].isEnabled = true
        for index in [1, 0, 1, 2, 1] {
            XCTAssertTrue(buttons[index].accessibilityActivate())
            await settle(window)
        }
        XCTAssertTrue(next.isEnabled)
        await activate(next, in: window, scroll: nil)
        XCTAssertEqual(presenter.confirmed, [[words[0], words[2], words[1]]])
        capture(window, name: "duplicate-identity-and-accessible-activation")
    }

    private func makeController(
        _ presenter: Presenter,
        localization: LocalizationManager,
        skip: Bool
    ) -> AccountConfirmViewController {
        let controller = AccountConfirmViewController(nib: R.nib.accountConfirmViewController)
        controller.presenter = presenter
        controller.localizationManager = localization
        if skip {
            controller
                .skipButtonTitle = LocalizableResource {
                    R.string.localizable.confirmationSkipAction(preferredLanguages: $0.rLanguages)
                }
        }
        return controller
    }

    private func fixtures(_ prefix: String, count: Int) -> [String] {
        (1 ... count).map { prefix + String(format: "%02d", $0) }
    }

    private func wordButtons(_ controller: UIViewController) -> [RoundedButton] {
        descendants(controller.view).compactMap { $0 as? RoundedButton }
    }

    private func nextButton(_ controller: UIViewController, locale: Locale) throws -> TriangularedButton {
        try XCTUnwrap(
            descendants(controller.view).compactMap { $0 as? TriangularedButton }
                .first {
                    $0.imageWithTitleView?.title == R.string.localizable
                        .commonContinue(preferredLanguages: locale.rLanguages)
                }
        )
    }

    private func scrollView(_ controller: UIViewController) throws -> UIScrollView {
        try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }.first)
    }

    private func assertWordLayout(_ buttons: [RoundedButton], file: StaticString = #filePath, line: UInt = #line) {
        for button in buttons {
            guard let parent = button.superview
            else { XCTFail("Choice has no parent", file: file, line: line); continue }
            XCTAssertGreaterThanOrEqual(button.frame.minX, 0, file: file, line: line)
            XCTAssertLessThanOrEqual(button.frame.maxX, parent.bounds.width + 0.5, file: file, line: line)
            XCTAssertGreaterThan(button.bounds.width, 0, file: file, line: line)
            XCTAssertGreaterThanOrEqual(button.bounds.height, 44, file: file, line: line)
            assertVisibleLabelsFit(button, file: file, line: line)
        }
        for (index, button) in buttons.enumerated() {
            for other in buttons.dropFirst(index + 1) {
                guard let parent = button.superview else { continue }
                let otherFrame = other.convert(other.bounds, to: parent)
                let overlap = button.frame.intersection(otherFrame)
                XCTAssertTrue(overlap.isNull || overlap.width < 0.5 || overlap.height < 0.5,
                              "Choices overlap: \(button.frame) and \(otherFrame)", file: file, line: line)
            }
        }
    }

    private func assertVisibleLabelsFit(_ view: UIView, file: StaticString = #filePath, line: UInt = #line) {
        for label in descendants(view).compactMap({ $0 as? UILabel }).filter({ self.isVisible($0) }) {
            let frame = label.convert(label.bounds, to: view)
            XCTAssertGreaterThanOrEqual(frame.minX, -0.5, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.maxX, view.bounds.width + 0.5, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.minY, -0.5, file: file, line: line)
            XCTAssertLessThanOrEqual(frame.maxY, view.bounds.height + 0.5, file: file, line: line)
            let fitting = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fitting.height, label.bounds.height + 0.5, file: file, line: line)
        }
    }

    private func isVisible(_ view: UIView) -> Bool {
        guard !view.isHidden, view.alpha > 0 else { return false }
        return view.superview.map { isVisible($0) } ?? true
    }

    private func reveal(_ control: UIControl, in window: UIWindow, scroll requestedScroll: UIScrollView?) async {
        var ancestor = control.superview
        var scroll = requestedScroll
        while scroll == nil, let current = ancestor {
            scroll = current as? UIScrollView
            ancestor = current.superview
        }
        if let scroll, control.isDescendant(of: scroll) {
            scroll.scrollRectToVisible(control.convert(control.bounds, to: scroll), animated: false)
        }
        await settle(window)
    }

    private func activate(_ control: UIControl, in window: UIWindow, scroll: UIScrollView?) async {
        await reveal(control, in: window, scroll: scroll)
        let frame = control.convert(control.bounds, to: window)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let hit = window.hitTest(point, with: nil)
        XCTAssertTrue(
            hit === control || hit?.isDescendant(of: control) == true,
            "Expected actual hit path for \(control): hit \(String(describing: hit))"
        )
        control.sendActions(for: .touchUpInside)
        await settle(window)
    }

    private func show(_ controller: UIViewController, category: UIContentSizeCategory) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
        window.traitCollection.performAsCurrent {
            window.rootViewController = FearlessNavigationController(rootViewController: controller)
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
        return window
    }

    private func settle(_ window: UIWindow) async {
        try? await Task.sleep(nanoseconds: 100_000_000)
        for _ in 0 ..< 60 {
            window.layoutIfNeeded()
            let moving = descendants(window).contains { !($0.layer.animationKeys() ?? []).isEmpty }
            if !moving { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Confirmation animations did not settle within three seconds")
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants($0) } }

    private func capture(_ window: UIWindow, name: String) {
        let picture = XCTAttachment(image: UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        })
        picture.name = "confirm-baseline-" + name
        picture.lifetime = .keepAlways
        add(picture)
        let metrics = descendants(window).compactMap { view -> String? in
            guard let label = view as? UILabel else { return nil }
            return "label=\(label.text ?? ""); font=\(label.font.fontName); size=\(label.font.pointSize); frame=\(label.convert(label.bounds, to: window)); fitting=\(label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)))"
        }.joined(separator: "\n")
        let diagnostic = XCTAttachment(string: metrics)
        diagnostic.name = "confirm-metrics-" + name
        diagnostic.lifetime = .keepAlways
        add(diagnostic)
    }
}
