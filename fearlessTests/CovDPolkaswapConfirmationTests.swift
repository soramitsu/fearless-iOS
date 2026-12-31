import BigInt
import Foundation
import SoraFoundation
import SoraKeystore
import enum SSFExtrinsicKit.ExtrinsicSubmissionTrackingError
import SSFUtils
import SSFModels
import UIKit
import XCTest

@testable import fearless

final class CovDSwapConfirmationRouterSpy: CovDRouterSpy, PolkaswapSwapConfirmationRouterInput {
    private(set) var completions: [String] = []
    private(set) var receipt: SheetAlertPresentableViewModel?

    override func present(viewModel: SheetAlertPresentableViewModel, from view: ControllerBackedProtocol?) {
        receipt = viewModel
        super.present(viewModel: viewModel, from: view)
    }

    func complete(on _: ControllerBackedProtocol?, hashString: String, chainAsset _: ChainAsset, completeClosure: (() -> Void)?) {
        completions.append(hashString)
        completeClosure?()
    }
}

final class CovDSwapConfirmationInteractorSpy: PolkaswapSwapConfirmationInteractorInput {
    private(set) weak var output: PolkaswapSwapConfirmationInteractorOutput?
    private(set) var updates: [Decimal] = []
    private(set) var submissions = 0

    func setup(with output: PolkaswapSwapConfirmationInteractorOutput) { self.output = output }
    func update(params: PolkaswapPreviewParams) { updates.append(params.fromAmount) }
    func submit() { submissions += 1 }
}

enum CovDSwapFixtures {
    static let tokenId = "0x" + String(repeating: "01", count: 32)

    static func chain(chainId: String = Chain.soraMain.genesisHash) -> ChainModel {
        CovDFixtures.soraChain(chainId: chainId, assets: [
            AssetModel(
                id: "xor", name: "SORA", symbol: "XOR", precision: 18, currencyId: PolkamarktConstants.feeAssetId,
                isUtility: true, isNative: true, type: .soraAsset
            ),
            AssetModel(
                id: "tkn", name: "Token", symbol: "TKN", precision: 18, currencyId: tokenId,
                isUtility: false, isNative: false, type: .soraAsset
            )
        ])
    }

    static func params(
        chain: ChainModel = chain(),
        wallet: MetaAccountModel = CovDFixtures.wallet(),
        from: Decimal = 2,
        to: Decimal = 1,
        variant: SwapVariant = .desiredInput,
        minMax: Decimal = 1,
        reversed: Bool = false,
        dex: UInt32 = 0
    ) -> PolkaswapPreviewParams {
        let xor = chain.chainAssets.first { $0.asset.symbol == "XOR" }!
        let token = chain.chainAssets.first { $0.asset.symbol == "TKN" }!
        return PolkaswapPreviewParams(
            wallet: wallet,
            soraChinAsset: xor,
            swapFromChainAsset: reversed ? token : xor,
            swapToChainAsset: reversed ? xor : token,
            fromAmount: from,
            toAmount: to,
            slippadgeTolerance: 0.5,
            swapVariant: variant,
            market: .smart,
            polkaswapDexForRoute: PolkaswapDex(name: "SORA", code: dex, assetId: PolkamarktConstants.feeAssetId),
            networkFee: BalanceViewModel(amount: "0.01 XOR", price: "$0.03"),
            detailsViewModel: PolkaswapAdjustmentDetailsViewModel(
                minMaxReceiveVieModel: nil,
                minMaxReceiveValue: minMax,
                route: "XOR → TKN",
                fromPerToTitle: "XOR per TKN",
                fromPerToValue: "2",
                toPerFromTitle: "TKN per XOR",
                toPerFromValue: "0.5"
            ),
            minMaxValue: minMax
        )
    }
}

final class CovDPolkaswapConfirmationTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() {
        CovDFixtures.tearDown(window)
        window = nil
        super.tearDown()
    }

    func testConfirmationScreenShowsQuoteAndHandlesResults() throws {
        let router = CovDSwapConfirmationRouterSpy()
        let interactor = CovDSwapConfirmationInteractorSpy()
        var completed = 0
        let presenter = PolkaswapSwapConfirmationPresenter(
            params: CovDSwapFixtures.params(),
            viewModelFactory: PolkaswapSwapConfirmationViewModelFactory(),
            interactor: interactor,
            router: router,
            completeClosure: { completed += 1 },
            localizationManager: LocalizationManager.shared,
            submissionAuthorizer: CovDSubmissionAuthorizerStub()
        )
        let controller = PolkaswapSwapConfirmationViewController(output: presenter, localizationManager: LocalizationManager.shared)
        window = try CovDFixtures.host(UINavigationController(rootViewController: controller))
        XCTAssertTrue(interactor.output === presenter)
        let labels = CovDFixtures.allLabels(in: controller.view).compactMap(\.text)
        XCTAssertTrue(labels.contains { $0.contains("XOR") }, labels.joined(separator: "|"))

        presenter.updateModule(with: CovDSwapFixtures.params(from: 3, variant: .desiredOutput))
        XCTAssertEqual(interactor.updates, [3])
        presenter.didTapConfirmButton()
        if MultiChainFeaturePolicy.current.polkaswapMutationsEnabled {
            XCTAssertEqual(interactor.submissions, 1)
        } else {
            XCTAssertEqual(router.infoTitles, ["Polkaswap actions paused"])
            XCTAssertEqual(interactor.submissions, 0)
        }
        presenter.didReceive(extrinsicResult: .success("0xswap"))
        XCTAssertEqual(router.completions, ["0xswap"])
        XCTAssertEqual(completed, 1)
        presenter.didReceive(extrinsicResult: .failure(CovDTestError.offline))
        XCTAssertTrue(router.errors.last?.contains("SORA-CHECK · DEX 0") == true)
        presenter.didTapBackButton()
        XCTAssertEqual(router.dismissCount, 1)
        presenter.applyLocalization()
    }

    func testReviewKeepsTheSubmittedRouteUntilCancellationOrDefiniteFailure() {
        final class Challenge: SubmissionAuthorizing {
            var reply: ((Bool) -> Void)?
            func authorizeSubmission(from _: ControllerBackedProtocol?, completion: @escaping (Bool) -> Void) {
                reply = completion
            }
        }
        MultiChainFeaturePolicy.update(.defaultConfig)
        let challenge = Challenge()
        let router = CovDSwapConfirmationRouterSpy()
        let interactor = CovDSwapConfirmationInteractorSpy()
        let presenter = PolkaswapSwapConfirmationPresenter(
            params: CovDSwapFixtures.params(),
            viewModelFactory: PolkaswapSwapConfirmationViewModelFactory(),
            interactor: interactor, router: router, completeClosure: nil,
            localizationManager: LocalizationManager.shared, submissionAuthorizer: challenge
        )
        let view = PolkaswapSwapConfirmationViewController(
            output: presenter, localizationManager: LocalizationManager.shared
        )
        view.loadViewIfNeeded()
        defer { withExtendedLifetime(view) {} }
        presenter.didTapConfirmButton()
        presenter.updateModule(with: CovDSwapFixtures.params(from: 3, dex: 3))
        XCTAssertTrue(interactor.updates.isEmpty)
        challenge.reply?(false)
        XCTAssertEqual(interactor.updates, [3])
        XCTAssertEqual(interactor.submissions, 0)
        presenter.didTapConfirmButton()
        presenter.updateModule(with: CovDSwapFixtures.params(from: 4, dex: 0))
        challenge.reply?(true)
        presenter.didTapConfirmButton()
        XCTAssertEqual(interactor.submissions, 1)
        XCTAssertEqual(interactor.updates, [3])
        presenter.didReceive(extrinsicResult: .failure(PolkaswapSubmissionError.feeUnavailable))
        XCTAssertTrue(router.errors.last?.hasSuffix("SORA-FEE · DEX 3") == true)
        XCTAssertEqual(interactor.updates, [3, 4])
    }

    func testViewModelFactoryDescribesBothSwapDirections() {
        let factory = PolkaswapSwapConfirmationViewModelFactory()
        let locale = Locale(identifier: "en_US")
        let input = factory.createViewModel(with: CovDSwapFixtures.params(), locale: locale)
        let output = factory.createViewModel(with: CovDSwapFixtures.params(variant: .desiredOutput), locale: locale)
        XCTAssertTrue(input.amountsText.string.hasPrefix("2"), input.amountsText.string)
        XCTAssertTrue(input.amountsText.string.contains("XOR"))
        XCTAssertTrue(input.amountsText.string.contains("TKN"))
        XCTAssertEqual(input.adjustmentDetailsViewModel.route, "XOR → TKN")
        XCTAssertEqual(input.networkFee.amount, "0.01 XOR")
        XCTAssertNotEqual(input.minMaxTitle, output.minMaxTitle)
    }

    func testSubmissionErrorsResolvedAmountsAndFeeCoverage() throws {
        let all: [PolkaswapSubmissionError] = [
            .actionsPaused, .disclaimerRequired, .selectedWalletChanged, .soraRuntimeUnavailable, .accountUnavailable,
            .watchOnly, .unregisteredAsset, .invalidAmount, .balanceUnavailable, .insufficientInputBalance,
            .insufficientFeeBalance
        ]
        XCTAssertEqual(Set(all.compactMap(\.errorDescription)).count, all.count)

        XCTAssertThrowsError(try PolkaswapSwapResolvedAmounts.resolve(CovDSwapFixtures.params(from: 0))) {
            XCTAssertEqual($0 as? PolkaswapSubmissionError, .invalidAmount)
        }
        let input = try PolkaswapSwapResolvedAmounts.resolve(CovDSwapFixtures.params(from: 2, to: 1, minMax: 1))
        XCTAssertEqual(input.desired, CovDLiquidityFixtures.planks(2))
        XCTAssertEqual(input.requiredInput, input.desired)
        let output = try PolkaswapSwapResolvedAmounts.resolve(
            CovDSwapFixtures.params(from: 2, to: 1, variant: .desiredOutput, minMax: 3)
        )
        XCTAssertEqual(output.desired, CovDLiquidityFixtures.planks(1))
        XCTAssertEqual(output.requiredInput, CovDLiquidityFixtures.planks(3))

        XCTAssertTrue(PolkaswapFeeCoverage.isSufficient(
            inputIsXor: false, outputIsXor: false, swapVariant: .desiredInput, amounts: input, xorBalance: 5, fee: 5
        ))
        XCTAssertFalse(PolkaswapFeeCoverage.isSufficient(
            inputIsXor: false, outputIsXor: true, swapVariant: .desiredOutput,
            amounts: PolkaswapSwapResolvedAmounts(desired: 1, slip: 9, requiredInput: 9), xorBalance: 0, fee: 2
        ))
    }

    func testRegisteredAssetResolverAndCallBuilder() throws {
        let chain = CovDSwapFixtures.chain()
        let params = CovDSwapFixtures.params(chain: chain)
        XCTAssertEqual(
            try PolkaswapRegisteredAssetResolver.exactAsset(params.swapToChainAsset, in: chain).asset.currencyId,
            CovDSwapFixtures.tokenId
        )
        XCTAssertEqual(
            try PolkaswapRegisteredAssetResolver.exactXorAsset(params.soraChinAsset, in: chain).asset.symbol,
            "XOR"
        )
        let otherChain = CovDSwapFixtures.chain(chainId: "covd-other")
        XCTAssertThrowsError(try PolkaswapRegisteredAssetResolver.exactAsset(params.swapToChainAsset, in: otherChain))
        XCTAssertThrowsError(try PolkaswapRegisteredAssetResolver.exactXorAsset(params.swapToChainAsset, in: chain))

        let builder = try PolkaswapSwapCallBuilder(
            callFactory: SubstrateCallFactoryDefault(runtimeService: CovDRuntimeProviderStub())
        ).builder(for: params)
        let spy = CovDExtrinsicBuilderSpy()
        _ = try builder(spy)
        XCTAssertEqual(spy.calls.first?.module, "LiquidityProxy")
        XCTAssertEqual(spy.calls.first?.call, "swap")

        let sameAsset = CovDSwapFixtures.params(chain: chain, reversed: false)
        let broken = PolkaswapPreviewParams(
            wallet: sameAsset.wallet, soraChinAsset: sameAsset.soraChinAsset, swapFromChainAsset: sameAsset.soraChinAsset,
            swapToChainAsset: sameAsset.soraChinAsset, fromAmount: 1, toAmount: 1, slippadgeTolerance: 0.5,
            swapVariant: .desiredInput, market: .smart, polkaswapDexForRoute: sameAsset.polkaswapDexForRoute,
            networkFee: sameAsset.networkFee, detailsViewModel: sameAsset.detailsViewModel, minMaxValue: 1
        )
        XCTAssertThrowsError(try PolkaswapSwapCallBuilder(
            callFactory: SubstrateCallFactoryDefault(runtimeService: CovDRuntimeProviderStub())
        ).builder(for: broken)) { XCTAssertEqual($0 as? PolkaswapSubmissionError, .unregisteredAsset) }
    }

    func testSubmissionAuthorizerFailsClosedBeforeRuntimeWork() async {
        let wallet = CovDFixtures.wallet()
        let settings = InMemorySettingsManager()
        PolkaswapDisclaimerPolicy.acceptCurrentVersion(in: settings)
        let authorizer = PolkaswapSubmissionAuthorizer(
            chainRegistry: CovDRegistryStub(),
            settings: settings,
            keystore: InMemoryKeychain(),
            accountInfoFetching: nil,
            selectedWallet: { wallet }
        )
        do {
            _ = try await authorizer.authorize(params: CovDSwapFixtures.params(wallet: wallet))
            XCTFail("expected a fail-closed error")
        } catch {
            let expected: [PolkaswapSubmissionError] = [.actionsPaused, .soraRuntimeUnavailable]
            XCTAssertTrue(expected.contains(error as? PolkaswapSubmissionError ?? .watchOnly), "\(error)")
        }
    }
}

final class PolkaswapDiagnosticTests: XCTestCase {
    func testDiagnosticMessagesContainOnlyTheKnownReasonAndRoute() {
        let locale = Locale(identifier: "en")
        var codes = Set<String>()
        for issue in PolkaswapDiagnostic.Issue.allCases {
            let diagnostic = PolkaswapDiagnostic(issue, dex: 3)
            let message = diagnostic.toErrorContent(for: locale).message
            XCTAssertTrue(codes.insert(diagnostic.code).inserted)
            XCTAssertTrue(message.hasSuffix("\n\n" + diagnostic.code))
            XCTAssertTrue(diagnostic.code.hasSuffix(" · DEX 3"))
            XCTAssertFalse(message.contains("polkaswap.error."))
            XCTAssertNotNil(diagnostic.errorDescription)
        }
        let secret = "Check failed. wss://private.invalid/?key=hidden"
        let error = NSError(domain: "node", code: 1010, userInfo: [NSLocalizedDescriptionKey: secret])
        let failure = PolkaswapDiagnostic.submission(error, dex: 0)
        XCTAssertEqual(failure.code, "SORA-CHECK · DEX 0")
        XCTAssertFalse(failure.toErrorContent(for: locale).message.contains("hidden"))
        let rpc = SSFUtils.JSONRPCError(message: secret, code: 1010, data: nil)
        XCTAssertEqual(PolkaswapDiagnostic.submission(rpc, dex: 3).issue, .rejected)
        let rejected = PolkaswapDiagnostic.submission(rpc, dex: 3).toErrorContent(for: locale)
        XCTAssertFalse(rejected.message.contains("hidden"))
        let stale = SSFUtils.JSONRPCError(message: "Stale", code: 1010, data: nil)
        XCTAssertNotEqual(PolkaswapDiagnostic.submission(stale, dex: 3).issue, .rejected)
        let japanese = failure.toErrorContent(for: Locale(identifier: "ja")).message
        XCTAssertNotEqual(japanese, failure.toErrorContent(for: locale).message)
        XCTAssertTrue(japanese.contains("SORA-CHECK · DEX 0"))
    }

    func testSubmissionIssuesDistinguishMissingDataFromInsufficientBalances() {
        let reasons: [(PolkaswapSubmissionError, String)] = [
            (.actionsPaused, "DISABLED"), (.disclaimerRequired, "DISCLAIMER"),
            (.selectedWalletChanged, "ACCOUNT"), (.soraRuntimeUnavailable, "NETWORK"),
            (.accountUnavailable, "SIGNER"), (.watchOnly, "SIGNER"), (.unregisteredAsset, "ASSETS"),
            (.invalidAmount, "QUOTE"), (.balanceUnavailable, "BALANCE-READ"),
            (.insufficientInputBalance, "BALANCE"), (.insufficientFeeBalance, "XOR"), (.feeUnavailable, "FEE")
        ]
        for (failure, suffix) in reasons {
            XCTAssertEqual(PolkaswapDiagnostic.submission(failure, dex: 0).code, "SORA-" + suffix + " · DEX 0")
        }
        let pool: [(ReviewedPolkaswapPoolSubmissionError, String)] = [
            (.actionsPaused, "DISABLED"), (.disclaimerRequired, "DISCLAIMER"), (.selectedWalletChanged, "ACCOUNT"),
            (.runtimeUnavailable, "NETWORK"), (.runtimeCallUnavailable, "NETWORK"), (.signerUnavailable, "SIGNER"),
            (.feeUnavailable, "FEE"), (.invalidPair, "ASSETS"), (.invalidAmount, "POOL"), (.poolUnavailable, "POOL"),
            (.positionUnavailable, "POSITION"), (.insufficientPosition, "POSITION"),
            (.balanceUnavailable, "BALANCE-READ"), (.insufficientAsset, "BALANCE"), (.insufficientFee, "XOR")
        ]
        for (failure, suffix) in pool {
            XCTAssertEqual(PolkaswapDiagnostic.submission(failure).code, "SORA-" + suffix)
        }
    }

    func testUnknownReceiptPreservesHashCopyAndExitOnDismissal() throws {
        let router = CovDSwapConfirmationRouterSpy()
        let hash = "0x" + String(repeating: "ab", count: 32)
        let pending = PendingSendError.outcomeUnknown(hash: hash)
        var leaves = 0
        router.presentPolkaswapFailure(pending, from: nil, locale: Locale(identifier: "en"), dex: 0) { leaves += 1 }
        let unknown = try XCTUnwrap(router.receipt)
        XCTAssertTrue(unknown.message?.contains("SORA-UNKNOWN · DEX 0") == true)
        XCTAssertTrue(unknown.message?.contains(hash) == true)
        XCTAssertFalse(unknown.actions.isEmpty)
        XCTAssertNotNil(unknown.externalDismissalCompletion)
        XCTAssertTrue(router.errors.isEmpty)
        unknown.dismissCompletion?()
        XCTAssertEqual(leaves, 1)
    }

    @MainActor
    func testCompactPendingSheetCanScrollAndCopyOnlyTheHash() throws {
        let hash = "0x" + String(repeating: "ab", count: 32)
        let pasteboard = CovHSendPasteboard()
        let pending = PendingSendError.outcomeUnknown(hash: hash)
        let model = pending.sheetViewModel(
            locale: Locale(identifier: "ja"),
            pasteboard: pasteboard,
            supportCode: PolkaswapDiagnostic.submission(pending, dex: 3).code
        )
        let sheet = SheetAlertViewLayout(viewModel: model)
        let root = UIViewController()
        let window = CovEHost.window(for: root)
        defer { CovEHost.close(window) }
        root.view.addSubview(sheet)
        sheet.frame = CGRect(x: 0, y: 0, width: 320, height: 370)
        sheet.layoutIfNeeded()
        let message = try XCTUnwrap(model.message)
        XCTAssertTrue(message.contains(hash))
        XCTAssertTrue(message.hasSuffix("SORA-UNKNOWN · DEX 3"))
        let label = try XCTUnwrap(CovEFind.label(message, in: sheet))
        let scroll = try XCTUnwrap(CovEFind.all(UIScrollView.self, in: sheet).first)
        XCTAssertTrue(label.isDescendant(of: scroll))
        XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height)
        let copy = try XCTUnwrap(model.actions.first?.button)
        XCTAssertGreaterThanOrEqual(copy.bounds.height, 44)
        scroll.scrollRectToVisible(copy.convert(copy.bounds, to: scroll), animated: false)
        copy.sendActions(for: .touchUpInside)
        XCTAssertEqual(pasteboard.string, hash)
    }

    func testMissingCheckpointAndUncertainSubmissionUseSeparateMessages() {
        let router = CovDSwapConfirmationRouterSpy()
        let locale = Locale(identifier: "en")
        router.presentPolkaswapFailure(PendingSendError.mortalEraUnavailable, from: nil, locale: locale, dex: 0)
        XCTAssertTrue(router.errors.first?.contains("SORA-CHECKPOINT · DEX 0") == true)
        let headerError = ExtrinsicSubmissionTrackingError.unreadableHeader
        XCTAssertEqual(PolkaswapDiagnostic.estimateIssue(headerError), .checkpoint)
        XCTAssertEqual(PolkaswapDiagnostic.estimateIssue(URLError(.timedOut)), .fee)
        let cases: [(Error, PolkaswapDiagnostic.Issue)] = [
            (ExtrinsicSubmissionTrackingError.unreadableHeader, .checkpoint),
            (PendingSendError.recordUnavailable, .storage), (PendingSendError.priorSendCheckFailed, .status),
            (PendingSendError.outcomeUnknown(hash: "0xab"), .unknown),
            (JSONRPCEngineError.submissionOutcomeUnknown, .unknown), (URLError(.timedOut), .network),
            (KeystoreError.unexpectedFail, .sign)
        ]
        for (error, issue) in cases {
            XCTAssertEqual(PolkaswapDiagnostic.submission(error, dex: 0).issue, issue)
        }
    }
}
