import Foundation
import XCTest
@testable import fearless

@MainActor
final class WalletDetailsFlowContractTests: XCTestCase {
    func testLoadingDeliversLocaleAndStartsInteractorExactlyOnce() throws {
        let context = try WalletDetailsContractFixture()
        XCTAssertEqual(context.interactor.setups, 1)
        XCTAssertEqual(context.view.locales.map(\.identifier), ["en"])
    }

    func testClosingPassesTheAttachedViewToTheRouter() throws {
        let context = try WalletDetailsContractFixture()
        context.presenter.didTapCloseButton()
        XCTAssertEqual(context.router.dismissed.count, 1)
        let dismissed = try XCTUnwrap(context.router.dismissed.first ?? nil)
        XCTAssertTrue(dismissed.controller === context.view)
    }

    func testNormalFlowCannotTriggerWholeWalletExport() throws {
        let context = try WalletDetailsContractFixture()
        context.presenter.didTapExportButton()
        XCTAssertTrue(context.router.exports.isEmpty)
    }

    func testChainDeliveryBuildsTheNormalStateForTheCurrentWallet() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.didReceive(chains: [chain])
        let request = try XCTUnwrap(context.factory.requests.last)
        XCTAssertEqual(request.chains.map(\.chainId), [chain.chainId])
        XCTAssertEqual(request.flow.wallet.metaId, "synthetic-details-first")
        XCTAssertFalse(request.exporting)
        guard case let .normal(model) = try XCTUnwrap(context.view.states.last)
        else { return XCTFail("Expected normal state") }
        XCTAssertEqual(model.walletName, "synthetic-details-first")
    }

    func testExportFlowBuildsExportStateWithoutChangingTheSuppliedAccounts() throws {
        let account = try WalletDetailsContractFixture.account()
        let context =
            try WalletDetailsContractFixture(flow: .export(
                wallet: WalletDetailsContractFixture.wallet(),
                accounts: [account]
            ))
        context.presenter.didReceive(chains: [account.chain])
        let request = try XCTUnwrap(context.factory.requests.last)
        XCTAssertTrue(request.exporting)
        guard case let .export(_, accounts) = request.flow else { return XCTFail("Expected export flow") }
        XCTAssertEqual(accounts.map(\.account), [account.account])
        guard case .export = try XCTUnwrap(context.view.states.last)
        else { return XCTFail("Expected export state") }
    }

    func testSearchRetainsTheLatestChainsAndPreservesTheInputText() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.didReceive(chains: [chain])
        context.presenter.searchTextDidChanged("  SyN  ")
        let request = try XCTUnwrap(context.factory.requests.last)
        XCTAssertEqual(request.search, "  SyN  ")
        XCTAssertEqual(request.chains.map(\.chainId), [chain.chainId])
    }

    func testClearingSearchRebuildsAllCurrentChains() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.didReceive(chains: [chain])
        context.presenter.searchTextDidChanged("missing")
        context.presenter.searchTextDidChanged(nil)
        XCTAssertNil(context.factory.requests.last?.search)
        XCTAssertEqual(context.factory.requests.last?.chains.map(\.chainId), [chain.chainId])
    }

    func testWalletChangeRebuildsWithNewFlowAndRetainsSearch() throws {
        let context = try WalletDetailsContractFixture()
        context.presenter.searchTextDidChanged("chain")
        context.presenter
            .didReceive(updatedFlow: .normal(
                wallet: WalletDetailsContractFixture
                    .wallet(id: "synthetic-details-second")
            ))
        XCTAssertEqual(context.factory.requests.last?.flow.wallet.metaId, "synthetic-details-second")
        XCTAssertEqual(context.factory.requests.last?.search, "chain")
    }

    func testLocalizationRebuildsUsingCurrentChainsAndSearch() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.didReceive(chains: [chain])
        context.presenter.searchTextDidChanged("chain")
        let previous = context.factory.requests.count
        context.presenter.applyLocalization()
        XCTAssertEqual(context.factory.requests.count, previous + 1)
        XCTAssertEqual(context.factory.requests.last?.search, "chain")
        XCTAssertEqual(context.factory.requests.last?.chains.map(\.chainId), [chain.chainId])
        XCTAssertEqual(context.view.locales.count, 2)
    }

    func testHandledErrorIsPresentedOnlyOnce() throws {
        let context = try WalletDetailsContractFixture()
        let error = NSError(domain: "SyntheticWalletDetails", code: 7)
        context.presenter.didReceive(error: error)
        XCTAssertEqual(context.router.errors.count, 1)
        XCTAssertEqual(context.router.errors.first as? NSError, error)
    }

    func testUnhandledErrorFallsBackToUndefinedError() throws {
        let context = try WalletDetailsContractFixture()
        context.router.handlesError = false
        context.presenter.didReceive(error: NSError(domain: "SyntheticWalletDetails", code: 7))
        XCTAssertEqual(context.router.errors.count, 2)
        guard case CommonError.undefined = try XCTUnwrap(context.router.errors.last)
        else { return XCTFail("Expected fallback") }
    }
}
