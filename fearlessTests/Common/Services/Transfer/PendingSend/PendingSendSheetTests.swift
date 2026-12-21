import SoraFoundation
import UIKit
import XCTest
@testable import fearless

/// Closing the "status is unknown" sheet must not leave an idle confirm button behind.
@MainActor
final class PendingSendSheetTests: XCTestCase {
    private let unknown = PendingSendError.outcomeUnknown(hash: "0x" + String(repeating: "5a", count: 32))
    private let locale = Locale(identifier: "en")
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        await MainActor.run { resetJournals() }
    }

    override func tearDown() async throws {
        await MainActor.run {
            CovDFixtures.tearDown(window)
            window = nil
            resetJournals()
        }
        try await super.tearDown()
    }

    func testClosingAnUnknownOutcomeLeavesAPushedConfirmation() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        let navigation = UINavigationController()
        navigation.viewControllers = [root, UIViewController(), confirmation]
        window = try CovDFixtures.host(navigation)

        XCTAssertTrue(Presenter().presentPendingSend(unknown, from: confirmation, locale: locale))
        try await closeSheet(over: confirmation)

        await eventually("the confirmation is left") { navigation.viewControllers == [root] }
    }

    func testClosingAnUnknownOutcomeDismissesAModalConfirmation() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        window = try CovDFixtures.host(root)
        let navigation = UINavigationController(rootViewController: confirmation)
        root.present(navigation, animated: false)

        XCTAssertTrue(Presenter().presentPendingSend(unknown, from: confirmation, locale: locale))
        try await closeSheet(over: confirmation)

        await eventually("the flow is dismissed") { root.presentedViewController == nil }
    }

    /// The lock screen dismisses the sheet and shows the PIN. The confirmation goes; the PIN stays.
    func testTheLockScreenLeavesAPushedConfirmationAndStays() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        let navigation = UINavigationController()
        navigation.viewControllers = [root, confirmation]
        window = try CovDFixtures.host(navigation)
        XCTAssertTrue(Presenter().presentPendingSend(unknown, from: confirmation, locale: locale))
        await eventually("the sheet is shown") { self.sheet(over: confirmation)?.viewIfLoaded?.window != nil }

        let pin = UIViewController()
        navigation.dismiss(animated: false) { navigation.present(pin, animated: false) }

        await eventually("the confirmation is left") { navigation.viewControllers == [root] }
        await eventually("the PIN is shown") { navigation.presentedViewController === pin }
    }

    func testClosingAHeldOperationKeepsTheConfirmation() async throws {
        let root = UIViewController()
        let confirmation = Confirmation()
        let navigation = UINavigationController()
        navigation.viewControllers = [root, confirmation]
        window = try CovDFixtures.host(navigation)

        XCTAssertTrue(Presenter().presentPendingSend(
            PendingSendError.priorSendUnresolved(canReplace: false), from: confirmation, locale: locale
        ))
        try await closeSheet(over: confirmation)

        await eventually("the sheet is gone") { navigation.presentedViewController == nil }
        XCTAssertEqual(navigation.viewControllers, [root, confirmation])
    }

    /// It sent nothing, so the screen stays; the hash can be copied, and every language has the text.
    func testAnUnverifiedEarlierTransferNamesItInEveryLanguage() {
        let hash = "0x" + String(repeating: "5a", count: 32)
        let error = PendingSendError.priorSendUnverified(hash: hash)
        XCTAssertTrue(error.provesNothingWasSent)
        XCTAssertFalse(error.walletConnectError.message.contains(hash))
        XCTAssertFalse("\(error)".contains(hash))
        let english = error.message(locale: locale)
        XCTAssertEqual(error.sheetViewModel(locale: locale).actions.count, 1)
        for language in ["en", "id", "ja", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
            let message = error.message(locale: Locale(identifier: language))
            XCTAssertTrue(message.hasSuffix("\n" + hash), language)
            if language != "en" {
                XCTAssertNotEqual(message, english, language)
                XCTAssertNotEqual(error.title(locale: Locale(identifier: language)), error.title(locale: locale), language)
            }
        }
    }

    // MARK: - What counts as seen

    /// Closing the sheet that tells what became of an earlier send settles that send, and the screen stays.
    func testClosingASheetThatTellsAnEarlierResultSettlesThatSend() async throws {
        for tells in [PendingSendError.priorSendSucceeded(hash:), PendingSendError.priorSendUnverified(hash:)] {
            try record("0xearlier")
            let confirmation = Confirmation()
            window = try CovDFixtures.host(confirmation)

            XCTAssertTrue(Presenter().presentPendingSend(tells("0xEARLIER"), from: confirmation, locale: locale))
            await eventually("the sheet is shown") { self.sheet(over: confirmation)?.viewIfLoaded?.window != nil }
            XCTAssertTrue(try isRecorded("0xearlier"), "It is on screen, but may not have been read")
            try await closeSheet(over: confirmation)

            await eventually("the earlier send is settled") { (try? self.isRecorded("0xearlier")) == false }
            CovDFixtures.tearDown(window)
        }
    }

    /// The lock screen took the sheet away: the next send tells it again.
    func testASheetTakenAwayByTheLockScreenSettlesNothing() async throws {
        try record("0xearlier")
        let confirmation = Confirmation()
        window = try CovDFixtures.host(confirmation)
        XCTAssertTrue(Presenter().presentPendingSend(
            PendingSendError.priorSendSucceeded(hash: "0xearlier"), from: confirmation, locale: locale
        ))
        await eventually("the sheet is shown") { self.sheet(over: confirmation)?.viewIfLoaded?.window != nil }

        confirmation.dismiss(animated: false)

        await eventually("the sheet is gone") { confirmation.presentedViewController == nil }
        XCTAssertTrue(try isRecorded("0xearlier"))
    }

    func testOnlyASheetThatTellsAnEarlierResultSettlesASend() {
        var seen: [String] = []
        let others: [PendingSendError] = [
            .outcomeUnknown(hash: "0x1"), .priorSendUnresolved(canReplace: true),
            .priorSendUnresolved(canReplace: false), .priorSendCheckFailed, .recordUnavailable, .nothingToCancel,
            .cancelUnavailable, .cancelFeeRose, .mortalEraUnavailable
        ]
        for error in others {
            error.sheetViewModel(locale: locale, markSeen: { seen.append($0) }).dismissCompletion?()
        }
        XCTAssertEqual(seen, [])

        var left = 0
        let results: [PendingSendError] = [
            .priorSendSucceeded(hash: "0x2"), .priorSendUnverified(hash: "0x3"), .priorSendCancelled(hash: "0x4")
        ]
        for error in results {
            let model = error.sheetViewModel(
                locale: locale, dismissCompletion: { left += 1 }, markSeen: { seen.append($0) }
            )
            XCTAssertNil(model.externalDismissalCompletion)
            model.dismissCompletion?()
        }
        XCTAssertEqual(seen, ["0x2", "0x3", "0x4"])
        XCTAssertEqual(left, 3)
    }

    /// The receipt settles the send it names once it is on screen, and no other.
    func testTheReceiptOnScreenSettlesItsSend() async throws {
        try record("0xsent")
        try record("0xother", scope: "substrate:other")
        let receipt = try XCTUnwrap(
            AllDoneAssembly.configureModule(chainAsset: nil, hashString: "0xsent")?.view.controller
        )
        let root = UIViewController()
        window = try CovDFixtures.host(root)
        receipt.loadViewIfNeeded()
        XCTAssertTrue(try isRecorded("0xsent"), "Loaded, but not shown")

        root.present(receipt, animated: false)

        await eventually("the send is settled") { (try? self.isRecorded("0xsent")) == false }
        XCTAssertTrue(try isRecorded("0xother"))
    }

    /// A dApp's request was stopped because an earlier transaction went through; closing that sheet settles it.
    func testClosingTheSheetOfAStoppedDAppRequestSettlesTheEarlierTransaction() async throws {
        let record = EvmPendingSendRecord(
            hash: "0xevm", nonce: 1, intent: EvmSendIntent(to: "0x1", value: "1", data: "0x"), recordedAt: Date(),
            earlierHashes: []
        )
        try PendingSendJournals.evm.save(record, for: "evm:1:0x1")
        let router = CovJWcSessionRouterSpy()
        let view = CovJWcSessionViewSpy()
        let session = CovJWcFixture.session()
        let presenter = try WalletConnectSessionPresenter(
            request: CovJWcFixture.request(), session: session, verification: .verified,
            viewModelFactory: CovJWcSessionFixture.factory(session: session, verification: .verified),
            preparer: CovJWcPreparerStub(outcome: .failure(PendingSendError.priorSendSucceeded(hash: "0xevm"))),
            logger: Logger.shared, interactor: CovJWcSessionInteractorStub(), router: router,
            localizationManager: CovJWcFixture.localization()
        )
        presenter.didLoad(view: view)
        presenter.didReceive(chainsResult: .success([CovJWcFixture.evmChain()]))
        presenter.didReceive(walletsResult: .success([AccountGenerator.generateMetaAccount()]))
        await eventually("the request is stopped") { router.sheets.count == 1 }
        XCTAssertNotNil(try PendingSendJournals.evm.record(for: "evm:1:0x1"))

        router.sheets.first?.dismissCompletion?()

        XCTAssertNil(try PendingSendJournals.evm.record(for: "evm:1:0x1"))
        withExtendedLifetime(view) {}
    }

    /// The sheet that stops a dApp's request names the earlier transaction in full, and its hash can be copied.
    func testTheSheetOfAStoppedDAppRequestOffersTheHash() async throws {
        let hash = "0x" + String(repeating: "5a", count: 32)
        let pasteboard = CovHSendPasteboard()
        let router = CovJWcSessionRouterSpy()
        let view = CovJWcSessionViewSpy()
        let session = CovJWcFixture.session()
        let presenter = try WalletConnectSessionPresenter(
            request: CovJWcFixture.request(), session: session, verification: .verified,
            viewModelFactory: CovJWcSessionFixture.factory(session: session, verification: .verified),
            preparer: CovJWcPreparerStub(outcome: .failure(PendingSendError.priorSendUnverified(hash: hash))),
            logger: Logger.shared, interactor: CovJWcSessionInteractorStub(), router: router,
            localizationManager: CovJWcFixture.localization(), pasteboard: pasteboard
        )
        presenter.didLoad(view: view)
        presenter.didReceive(chainsResult: .success([CovJWcFixture.evmChain()]))
        presenter.didReceive(walletsResult: .success([AccountGenerator.generateMetaAccount()]))
        await eventually("the request is stopped") { router.sheets.count == 1 }

        let sheet = try XCTUnwrap(router.sheets.first)
        XCTAssertTrue(sheet.message?.contains(hash) == true)
        XCTAssertEqual(sheet.actions.count, 1)
        sheet.actions.first?.handler?()
        XCTAssertEqual(pasteboard.string, hash)
        withExtendedLifetime(view) {}
    }

    /// These screens tell a success with a message that goes by itself. It settles the operation only while its screen
    /// is there: pulled down before the answer, nobody was told.
    func testAShortSuccessMessageSettlesTheOperationOnlyWhileItsScreenIsThere() throws {
        for (name, make) in briefScreens {
            try record("0xbrief")
            let gone = try make()
            gone.succeed("0xbrief")
            XCTAssertTrue(try isRecorded("0xbrief"), "\(name): its screen is not there")

            let shown = try make()
            let window = try CovDFixtures.host(shown.controller)
            shown.succeed("0xbrief")
            XCTAssertFalse(try isRecorded("0xbrief"), name)
            CovDFixtures.tearDown(window)
        }
    }

    private var briefScreens: [(String, () throws -> BriefScreen)] {
        [
            ("rebond", {
                let f = try RebondConfirmationPresentationFixture()
                f.ready()
                f.presenter.confirm()
                return BriefScreen(controller: f.view) { f.presenter.didSubmitRebonding(result: .success($0)) }
            }),
            ("redeem", {
                let f = try RedeemConfirmationPresentationFixture()
                f.ready()
                f.presenter.confirm()
                return BriefScreen(controller: f.view) { f.presenter.didSubmitRedeeming(result: .success($0)) }
            }),
            ("payout on the relay", {
                let f = try PayoutConfirmationPresentationFixture()
                f.ready()
                f.presenter.proceed()
                return BriefScreen(controller: f.view) { f.presenter.didCompletePayout(txHashes: [$0]) }
            }),
            ("payout of a pool", {
                let f = try PayoutConfirmationPresentationFixture()
                f.ready()
                f.presenter.proceed()
                return BriefScreen(controller: f.view) { f.presenter.didCompletePayout(result: .success($0)) }
            }),
            ("pool join", {
                let router = CovCPJJoinConfirmRouterDouble(), view = CovCPJJoinConfirmViewDouble()
                let presenter = try OperationScreens.poolJoin(router: router)
                presenter.didLoad(view: view)
                presenter.didTapConfirmButton()
                return BriefScreen(controller: view.controller, owns: [view]) {
                    presenter.didReceive(extrinsicResult: .success($0))
                }
            }),
            ("pool roles", {
                let router = CovCPJRolesRouterDouble(), view = CovCPJRolesViewDouble()
                let presenter = try OperationScreens.poolRoles(router: router)
                presenter.didLoad(view: view)
                return BriefScreen(controller: view.controller, owns: [view]) {
                    presenter.didReceive(extrinsicResult: .success($0))
                }
            }),
            ("reward destination", {
                let wireframe = CovCBPRDCWireframeDouble(), view = CovCBPRDCViewDouble()
                let presenter = OperationScreens.rewardDestination(wireframe: wireframe)
                presenter.view = view
                return BriefScreen(controller: view.controller, owns: [view, wireframe]) {
                    presenter.didSubmitRewardDest(result: .success($0))
                }
            }),
            ("controller", {
                let wireframe = CovCABCACWireframe(), view = CovCABCACView()
                let presenter = try OperationScreens.controller(wireframe: wireframe)
                presenter.view = view
                presenter.wireframe = wireframe
                return BriefScreen(controller: view, owns: [wireframe]) {
                    presenter.didConfirmed(result: .success($0))
                }
            })
        ]
    }

    func testAScreenCanBeReadOnlyInFrontAndUnlocked() throws {
        let confirmation = Confirmation()
        XCTAssertFalse(VisibleReceipt.isOnScreen(confirmation, state: .active, isLocked: false), "In no window")
        window = try CovDFixtures.host(confirmation)
        XCTAssertTrue(VisibleReceipt.isOnScreen(confirmation, state: .active, isLocked: false))
        XCTAssertFalse(VisibleReceipt.isOnScreen(confirmation, state: .inactive, isLocked: false))
        XCTAssertFalse(VisibleReceipt.isOnScreen(confirmation, state: .background, isLocked: false))
        XCTAssertFalse(VisibleReceipt.isOnScreen(confirmation, state: .active, isLocked: true))
        XCTAssertFalse(VisibleReceipt.isOnScreen(nil, state: .active, isLocked: false))
    }

    func testOtherErrorsAreLeftToTheScreen() throws {
        let confirmation = Confirmation()
        window = try CovDFixtures.host(confirmation)

        XCTAssertFalse(Presenter().presentPendingSend(CommonError.network, from: confirmation, locale: locale))

        XCTAssertNil(confirmation.presentedViewController)
    }

    private struct BriefScreen {
        let controller: UIViewController
        /// What the presenter holds weakly.
        var owns: [AnyObject] = []
        let succeed: (String) -> Void
    }

    private func resetJournals() {
        SubstratePendingSendTestJournal.reset()
        EvmPendingSendTestJournal.reset()
    }

    private func record(_ hash: String, scope: String = "substrate:chain:account") throws {
        try PendingSendJournals.substrate.save(
            SubstratePendingSendRecord(hash: hash, nonce: 1, mortalityEndBlock: 64, recordedAt: Date()), for: scope
        )
    }

    private func isRecorded(_ hash: String) throws -> Bool {
        try PendingSendJournals.substrate.records { _ in true }.values.contains { $0.hash == hash }
    }

    private func sheet(over controller: UIViewController) -> SheetAletViewController? {
        controller.presentedViewController as? SheetAletViewController
            ?? controller.navigationController?.presentedViewController as? SheetAletViewController
    }

    private func closeSheet(over controller: UIViewController) async throws {
        await eventually("the sheet is shown") {
            let sheet = self.sheet(over: controller)
            return sheet?.viewIfLoaded?.window != nil && sheet?.isBeingPresented == false
        }
        try XCTUnwrap(sheet(over: controller)).rootView.closeButton.sendActions(for: .touchUpInside)
    }
}

private final class Presenter: SheetAlertPresentable {}

private final class Confirmation: UIViewController, ControllerBackedProtocol {}
