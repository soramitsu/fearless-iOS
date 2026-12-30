import UIKit
import FearlessWalletConnect
import XCTest
@testable import fearless

@MainActor
final class WCProposalFactoryTests: XCTestCase {
    private let data = WCProposalData()
    private let modelFactory = WalletConnectModelFactoryImpl()
    private let locale = Locale(identifier: "en")

    private func proposalFactory(optional: Bool = true) throws -> WalletConnectProposalViewModelFactoryImpl {
        try WalletConnectProposalViewModelFactoryImpl(
            status: .proposal(data.proposal(optional: optional)), walletConnectModelFactory: modelFactory
        )
    }

    private func proposalModel(optional: Bool = true) throws -> WalletConnectProposalViewModel {
        try proposalFactory(optional: optional).buildProposalSessionViewModel(
            proposal: data.proposal(optional: optional), chains: data.chains, wallets: data.wallets, locale: locale
        )
    }

    func testProposalRendersDappHostAndBothChainSections() throws {
        let model = try proposalModel()
        XCTAssertEqual(model.cells.count, 7)
        guard case let .dAppInfo(dapp) = model.cells[0],
              case let .requiredNetworks(required) = model.cells[1],
              case let .optionalNetworks(optional) = model.cells[3] else { return XCTFail("Missing ordered details") }
        XCTAssertEqual(dapp.title, "Fixture")
        XCTAssertEqual(dapp.subtitle, "example.invalid")
        XCTAssertEqual(required.subtitle, "Alpha")
        XCTAssertEqual(optional.subtitle, "Beta")
    }

    func testProposalDefaultsToExactlyItsFirstWallet() throws {
        var model = try proposalModel()
        XCTAssertEqual(model.selectedWalletIds, ["alice"])
        let names = model.cells.compactMap { cell -> String? in
            if case let .wallet(row) = cell { return row.walletName }
            return nil
        }
        XCTAssertEqual(names, ["alice", "bob"])
    }

    func testAbsentOptionalNamespaceOmitsBothOptionalRows() throws {
        let model = try proposalModel(optional: false)
        XCTAssertEqual(model.cells.count, 5)
        XCTAssertFalse(model.cells.contains { if case .optionalNetworks = $0 { return true }; return false })
        XCTAssertFalse(model.cells.contains { if case .optionalExpandable = $0 { return true }; return false })
    }

    func testMissingRequiredChainThrowsInsteadOfDisplayingApproval() throws {
        let factory = try proposalFactory()
        XCTAssertThrowsError(try factory.buildProposalSessionViewModel(
            proposal: data.proposal(), chains: [data.chains[1]], wallets: data.wallets, locale: locale
        )) { XCTAssertEqual($0.localizedDescription, AutoNamespacesError.requiredChainsNotSatisfied.localizedDescription) }
    }

    func testUnknownOptionalChainDoesNotBlockRequiredNetwork() throws {
        let model = try proposalFactory().buildProposalSessionViewModel(
            proposal: data.proposal(), chains: [data.chains[0]], wallets: data.wallets, locale: locale
        )
        XCTAssertFalse(model.cells.contains { if case .optionalNetworks = $0 { return true }; return false })
        guard case let .requiredNetworks(required) = model.cells[1] else { return XCTFail("Required network missing") }
        XCTAssertEqual(required.subtitle, "Alpha")
    }

    func testRequiredPermissionExpansionPreservesItsExactScopes() throws {
        let model = try proposalModel()
        let changed = try XCTUnwrap(proposalFactory().didTapOn(IndexPath(row: 2, section: 0), cells: model.cells))
        guard case let .requiredExpandable(row) = changed.cells[2]
        else { return XCTFail("Missing required permissions") }
        XCTAssertTrue(row.isExpanded)
        XCTAssertEqual(row.chain, "Alpha")
        XCTAssertEqual(row.methods, "polkadot_signMessage")
        XCTAssertEqual(row.events, "accountsChanged")
        XCTAssertEqual(changed.indexPath, IndexPath(row: 2, section: 0))
    }

    func testOptionalPermissionCanExpandThenCollapseIndependently() throws {
        let factory = try proposalFactory()
        let model = try proposalModel()
        let open = try XCTUnwrap(factory.didTapOn(IndexPath(row: 4, section: 0), cells: model.cells))
        let closed = try XCTUnwrap(factory.didTapOn(IndexPath(row: 4, section: 0), cells: open.cells))
        guard case let .optionalExpandable(row) = closed.cells[4],
              case let .requiredExpandable(required) = closed.cells[2] else { return XCTFail("Missing scopes") }
        XCTAssertFalse(row.isExpanded)
        XCTAssertFalse(required.isExpanded)
        XCTAssertEqual(row.methods, "polkadot_signTransaction")
        XCTAssertEqual(row.events, "chainChanged")
    }

    func testWalletTogglePreservesTheOtherWalletSelection() throws {
        let factory = try proposalFactory()
        let model = try proposalModel()
        var changed = try XCTUnwrap(factory.didTapOn(IndexPath(row: 6, section: 0), cells: model.cells))
        XCTAssertEqual(changed.selectedWalletIds, ["alice", "bob"])
        var onlyBob = try XCTUnwrap(factory.didTapOn(IndexPath(row: 5, section: 0), cells: changed.cells))
        XCTAssertEqual(onlyBob.selectedWalletIds, ["bob"])
    }

    func testInformationalRowsAndInvalidIndexesHaveNoReplacementModel() throws {
        let factory = try proposalFactory()
        let model = try proposalModel()
        for row in [-1, 0, 1, 3, model.cells.count] {
            XCTAssertNil(factory.didTapOn(IndexPath(row: row, section: 0), cells: model.cells))
        }
    }

    func testActiveSessionFindsItsWalletByActualChainAddress() throws {
        let session = try data.session(wallet: 1)
        let factory = WalletConnectProposalViewModelFactoryImpl(
            status: .active(session),
            walletConnectModelFactory: modelFactory
        )
        var model = try factory.buildActiveSessionViewModel(
            session: session, chains: data.chains, wallets: data.wallets, locale: locale
        )
        XCTAssertEqual(model.cells.count, 3)
        XCTAssertEqual(model.selectedWalletIds, ["bob"])
        XCTAssertNotNil(model.expiryDate)
    }

    func testActiveSessionDoesNotListAnUnrelatedWallet() throws {
        let session = try data.session(wallet: 1)
        let factory = WalletConnectProposalViewModelFactoryImpl(
            status: .active(session),
            walletConnectModelFactory: modelFactory
        )
        var model = try factory.buildActiveSessionViewModel(
            session: session, chains: data.chains, wallets: [data.wallets[0]], locale: locale
        )
        XCTAssertEqual(model.cells.count, 2)
        XCTAssertNil(model.selectedWalletIds)
    }

    func testActiveSessionWalletRowCannotBeDeselected() throws {
        let session = try data.session()
        let factory = WalletConnectProposalViewModelFactoryImpl(
            status: .active(session),
            walletConnectModelFactory: modelFactory
        )
        let model = try factory.buildActiveSessionViewModel(
            session: session, chains: data.chains, wallets: data.wallets, locale: locale
        )
        XCTAssertNil(factory.didTapOn(IndexPath(row: 2, section: 0), cells: model.cells))
    }

    func testActivePermissionExpansionKeepsTheDisplayedExpiry() throws {
        let session = try data.session()
        let factory = WalletConnectProposalViewModelFactoryImpl(
            status: .active(session),
            walletConnectModelFactory: modelFactory
        )
        let model = try factory.buildActiveSessionViewModel(
            session: session, chains: data.chains, wallets: data.wallets, locale: locale
        )
        let expiry = try XCTUnwrap(model.expiryDate)
        let changed = try XCTUnwrap(factory.didTapOn(IndexPath(row: 1, section: 0), cells: model.cells))
        XCTAssertEqual(changed.expiryDate, expiry)
    }
}
