import Foundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class WalletDetailsMenuContractTests: XCTestCase {
    func testOrdinaryAccountRequestsExportOptionsForTheExactAccount() throws {
        let context = try WalletDetailsContractFixture()
        let account = try WalletDetailsContractFixture.account()
        context.presenter.showActions(for: account.chain, account: account.account)
        XCTAssertEqual(context.interactor.exportRequests.map(\.account), [account.account])
        XCTAssertTrue(context.router.menus.isEmpty)
    }

    func testMissingAccountOffersCreateImportAndSkipWithoutExportLookup() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.showActions(for: chain, account: nil)
        let request = try XCTUnwrap(context.router.missing.first)
        XCTAssertEqual(request.options, [.create, .import, .skip])
        XCTAssertEqual(request.model.chain.chainId, chain.chainId)
        XCTAssertEqual(request.model.meta.metaId, "synthetic-details-first")
        XCTAssertTrue(context.interactor.exportRequests.isEmpty)
    }

    func testAlreadySkippedChainDoesNotOfferSkipAgain() throws {
        let chain = WalletDetailsContractFixture.chain()
        let context =
            try WalletDetailsContractFixture(flow: .normal(
                wallet: WalletDetailsContractFixture
                    .wallet(unused: [chain.chainId])
            ))
        context.presenter.showActions(for: chain, account: nil)
        XCTAssertEqual(context.router.missing.first?.options, [.create, .import])
    }

    func testMissingUniversalAccountDoesNotOfferUnsupportedCreateOrImport() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain(id: UniversalWalletRegistry.solanaMainnet.chainId)
        context.presenter.showActions(for: chain, account: nil)
        XCTAssertTrue(context.router.missing.isEmpty)
        XCTAssertTrue(context.router.menus.isEmpty)
        XCTAssertTrue(context.interactor.exportRequests.isEmpty)
    }

    func testUniversalAccountOnlyOffersCopyAndBypassesExportLookup() throws {
        let chain = WalletDetailsContractFixture.chain(id: UniversalWalletRegistry.solanaMainnet.chainId)
        let key = Data(repeating: 0x71, count: 32)
        let wallet = WalletDetailsContractFixture.wallet(accounts: [ChainAccountModel(
            chainId: chain.chainId, accountId: key, publicKey: key, cryptoType: 0, ethereumBased: false
        )])
        let context = try WalletDetailsContractFixture(flow: .normal(wallet: wallet))
        let account = try WalletDetailsContractFixture.account(chain: chain, wallet: wallet)
        XCTAssertTrue(account.matchesWallet(wallet), "Universal fixture belongs to the actual selected wallet")
        context.presenter.showActions(for: chain, account: account.account)
        let menu = try XCTUnwrap(context.router.menus.first)
        XCTAssertEqual(menu.items.map(WalletDetailsContractFixture.actionName), ["copy"])
        XCTAssertTrue(context.interactor.exportRequests.isEmpty)
    }

    func testUnrenderableAccountDoesNotProduceAnActionMenu() throws {
        let chain = WalletDetailsContractFixture.chain(id: UniversalWalletRegistry.solanaMainnet.chainId)
        let wallet = WalletDetailsContractFixture.wallet(accounts: [ChainAccountModel(
            chainId: chain.chainId, accountId: Data(), publicKey: Data(), cryptoType: 0, ethereumBased: false
        )])
        let context = try WalletDetailsContractFixture(flow: .normal(wallet: wallet))
        let account = try WalletDetailsContractFixture.account(chain: chain, wallet: wallet)
        XCTAssertTrue(account.matchesWallet(wallet), "Fixture must pass wallet ownership before address rendering")
        XCTAssertNil(account.account.toAddress(), "Fixture must exercise failed address rendering")
        context.presenter.didReceiveExportOptions(options: [.keystore], for: account)
        XCTAssertTrue(context.router.menus.isEmpty)
    }

    func testOrdinaryMenuRetainsTheExpectedActionsAndChain() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        let menu = try XCTUnwrap(context.router.menus.first)
        XCTAssertEqual(
            menu.items.map(WalletDetailsContractFixture.actionName),
            ["copy", "node", "export", "replace"]
        )
        XCTAssertEqual(menu.chain.chainId, "synthetic-details-chain")
    }

    func testExportSelectionCarriesTheSelectedAccountAndAvailableOptions() throws {
        let context = try WalletDetailsContractFixture()
        let account = try WalletDetailsContractFixture.account()
        try context.showMenu(account, options: [.seed, .keystore])
        try context.choose("export")
        let route = try XCTUnwrap(context.router.exports.first)
        XCTAssertEqual(route.options, [.seed, .keystore])
        guard case let .single(chain, address, wallet) = route.flow
        else { return XCTFail("Expected single account export") }
        XCTAssertEqual(chain.chainId, account.chain.chainId)
        XCTAssertEqual(address, account.account.toAddress())
        XCTAssertEqual(wallet.metaId, account.account.walletId)
    }

    func testNodeSelectionRoutesTheExactChain() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("node")
        XCTAssertEqual(context.router.nodes.map(\.chainId), ["synthetic-details-chain"])
    }

    func testReplacementCreateRetainsTheSelectedWalletAndChain() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("replace")
        let request = try XCTUnwrap(context.router.replacements.first)
        let index = try XCTUnwrap(request.0.firstIndex(of: .create))
        request.1(index)
        let route = try XCTUnwrap(context.router.created.first)
        XCTAssertEqual(route.meta.metaId, "synthetic-details-first")
        XCTAssertEqual(route.chain.chainId, "synthetic-details-chain")
        XCTAssertTrue(context.router.imported.isEmpty)
    }

    func testReplacementImportRetainsTheSelectedWalletAndChain() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("replace")
        let request = try XCTUnwrap(context.router.replacements.first)
        let index = try XCTUnwrap(request.0.firstIndex(of: .import))
        request.1(index)
        let route = try XCTUnwrap(context.router.imported.first)
        XCTAssertEqual(route.meta.metaId, "synthetic-details-first")
        XCTAssertEqual(route.chain.chainId, "synthetic-details-chain")
        XCTAssertTrue(context.router.created.isEmpty)
    }

    func testSkipSelectionMarksOnlyTheChosenChain() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.showActions(for: chain, account: nil)
        let request = try XCTUnwrap(context.router.missing.first)
        request.callback(chain)
        XCTAssertEqual(context.interactor.unused.map(\.chainId), [chain.chainId])
    }

    func testActionCallbackDoesNothingAfterTheViewIsDetached() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        context.presenter.view = nil
        try context.choose("node")
        XCTAssertTrue(context.router.nodes.isEmpty)
    }

    func testHeldMenuCallbackDoesNotRetainThePresenter() throws {
        var context: WalletDetailsContractFixture? = try WalletDetailsContractFixture()
        try context?.showMenu()
        weak var presenter = context?.presenter
        let router = try XCTUnwrap(context?.router)
        let menu = try XCTUnwrap(router.menus.first)
        let index = try XCTUnwrap(menu.items.firstIndex { WalletDetailsContractFixture.actionName($0) == "node" })
        context = nil
        XCTAssertNil(presenter)
        menu.callback(index)
        XCTAssertTrue(router.nodes.isEmpty)
    }

    func testOldExportMenuCannotCombineThePreviousAddressWithANewWallet() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        context.presenter
            .didReceive(updatedFlow: .normal(
                wallet: WalletDetailsContractFixture
                    .wallet(id: "synthetic-details-second")
            ))
        try context.choose("export")
        XCTAssertTrue(context.router.exports.isEmpty, "An action must be reviewed again after its wallet changes")
    }

    func testOldSkipCallbackCannotChangeTheNewlySelectedWallet() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.showActions(for: chain, account: nil)
        let request = try XCTUnwrap(context.router.missing.first)
        context.presenter
            .didReceive(updatedFlow: .normal(
                wallet: WalletDetailsContractFixture
                    .wallet(id: "synthetic-details-second")
            ))
        request.callback(chain)
        XCTAssertTrue(context.interactor.unused.isEmpty)
    }

    func testOldReplacementSubmenuCannotCreateForAPreviousWallet() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("replace")
        let request = try XCTUnwrap(context.router.replacements.first)
        context.presenter
            .didReceive(updatedFlow: .normal(
                wallet: WalletDetailsContractFixture
                    .wallet(id: "synthetic-details-second")
            ))
        request.1(try XCTUnwrap(request.0.firstIndex(of: .create)))
        XCTAssertTrue(context.router.created.isEmpty)
    }

    func testOldExportOptionsReplyCannotOpenAnActionMenuForTheNewWallet() throws {
        let context = try WalletDetailsContractFixture()
        let oldAccount = try WalletDetailsContractFixture.account()
        context.presenter
            .didReceive(updatedFlow: .normal(
                wallet: WalletDetailsContractFixture
                    .wallet(id: "synthetic-details-second")
            ))
        context.presenter.didReceiveExportOptions(options: [.keystore], for: oldAccount)
        XCTAssertTrue(context.router.menus.isEmpty)
    }
}

@MainActor
final class WalletDetailsCallbackGuardTests: XCTestCase {
    func testInvalidActionIndexesDoNotRouteAndValidSelectionStillWorks() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        let menu = try XCTUnwrap(context.router.menus.first)
        for index in [-1, menu.items.count, Int.max] { menu.callback(index) }
        XCTAssertTrue(context.router.nodes.isEmpty)
        XCTAssertTrue(context.router.exports.isEmpty)
        XCTAssertTrue(context.router.replacements.isEmpty)
        XCTAssertTrue(context.router.urls.isEmpty)
        XCTAssertEqual(context.router.notifications, 0)
        try context.choose("node")
        XCTAssertEqual(context.router.nodes.map(\.chainId), ["synthetic-details-chain"])
    }

    func testInvalidReplacementIndexesDoNotRouteAndValidImportStillWorks() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("replace")
        let request = try XCTUnwrap(context.router.replacements.first)
        for index in [-1, request.0.count, Int.max] { request.1(index) }
        XCTAssertTrue(context.router.created.isEmpty)
        XCTAssertTrue(context.router.imported.isEmpty)
        request.1(try XCTUnwrap(request.0.firstIndex(of: .import)))
        XCTAssertEqual(context.router.imported.first?.meta.metaId, "synthetic-details-first")
    }

    func testOldActionIsInvalidAfterSwitchingAwayAndBackToTheSameWallet() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        context.presenter.didReceive(updatedFlow: .normal(wallet: WalletDetailsContractFixture.wallet(id: "second")))
        context.presenter.didReceive(updatedFlow: .normal(wallet: WalletDetailsContractFixture.wallet()))
        try context.choose("export")
        XCTAssertTrue(context.router.exports.isEmpty)
        context.presenter.didReceiveExportOptions(
            options: [.keystore], for: try WalletDetailsContractFixture.account()
        )
        XCTAssertEqual(context.router.menus.count, 2)
        try context.choose("export", menu: 1)
        XCTAssertEqual(context.router.exports.count, 1)
    }

    func testOldSkipIsInvalidAfterSwitchingAwayAndBackToTheSameWallet() throws {
        let context = try WalletDetailsContractFixture()
        let chain = WalletDetailsContractFixture.chain()
        context.presenter.showActions(for: chain, account: nil)
        let old = try XCTUnwrap(context.router.missing.first)
        context.presenter.didReceive(updatedFlow: .normal(wallet: WalletDetailsContractFixture.wallet(id: "second")))
        context.presenter.didReceive(updatedFlow: .normal(wallet: WalletDetailsContractFixture.wallet()))
        old.callback(chain)
        XCTAssertTrue(context.interactor.unused.isEmpty)
        context.presenter.showActions(for: chain, account: nil)
        try XCTUnwrap(context.router.missing.last).callback(chain)
        XCTAssertEqual(context.interactor.unused.map(\.chainId), [chain.chainId])
    }

    func testReplacementIsInvalidAfterSwitchingAwayAndBackToTheSameWallet() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("replace")
        let old = try XCTUnwrap(context.router.replacements.first)
        context.presenter.didReceive(updatedFlow: .normal(wallet: WalletDetailsContractFixture.wallet(id: "second")))
        context.presenter.didReceive(updatedFlow: .normal(wallet: WalletDetailsContractFixture.wallet()))
        old.1(try XCTUnwrap(old.0.firstIndex(of: .create)))
        XCTAssertTrue(context.router.created.isEmpty)
        XCTAssertTrue(context.router.imported.isEmpty)
    }

    func testReplacementDoesNotNavigateAfterTheViewIsDetached() throws {
        let context = try WalletDetailsContractFixture()
        try context.showMenu()
        try context.choose("replace")
        let request = try XCTUnwrap(context.router.replacements.first)
        context.presenter.view = nil
        request.1(try XCTUnwrap(request.0.firstIndex(of: .create)))
        XCTAssertTrue(context.router.created.isEmpty)
    }
}
