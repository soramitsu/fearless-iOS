import XCTest
import UIKit
import SoraFoundation
import FearlessWalletConnect
import SSFModels
@testable import fearless

enum CovJWalletConnectFixture {
    static let locale = Locale(identifier: "en_US")

    static func chain(id: String = "1", name: String = "Ethereum") -> ChainModel {
        ChainModel(rank: 1, disabled: false, chainId: id, parentId: nil, paraId: nil, name: name,
                   xcm: nil, nodes: [], addressPrefix: 42, types: nil, icon: nil, options: [.ethereumBased],
                   externalApi: nil, selectedNode: nil, customNodes: nil, iosMinAppVersion: nil, identityChain: nil)
    }

    static func proposal(required: [String: ProposalNamespace] = [:],
                         optional: [String: ProposalNamespace]? = nil) -> Session.Proposal {
        Session.Proposal(id: 1, pairingTopic: "pairing",
                         proposer: AppMetadata(name: "Example dApp", description: "Test", url: "https://example.invalid/app", icons: []),
                         requiredNamespaces: required, optionalNamespaces: optional, sessionProperties: nil,
                         expiryDate: Date(timeIntervalSince1970: 1_800_000_000))
    }

    static func session(required: [String: ProposalNamespace] = [:],
                        optional: [String: ProposalNamespace]? = [:],
                        namespaces: [String: SessionNamespace] = [:]) -> Session {
        Session(topic: "session", pairingTopic: "pairing",
                peer: AppMetadata(name: "Example dApp", description: "Test", url: "https://example.invalid/app", icons: []),
                requiredNamespaces: required, optionalNamespaces: optional, namespaces: namespaces,
                sessionProperties: nil, expiryDate: Date(timeIntervalSince1970: 1_800_000_000))
    }

    static func wallets(in model: WalletConnectProposalViewModel) -> [WalletConnectProposalCellModel.WalletViewModel] {
        model.cells.compactMap { cell in
            if case let .wallet(wallet) = cell { return wallet }
            return nil
        }
    }
}

final class CovJWalletConnectResolver: WalletConnectModelFactory {
    var resolutions: [String: ChainModel] = [:]
    var approvedWallets: [MetaAccountModel] = []
    var optionalIds: [String]?
    var namespaces: [String: SessionNamespace] = [:]

    func createSessionNamespaces(from proposal: Session.Proposal, wallets: [MetaAccountModel],
                                 chains: [ChainModel], optionalChainIds: [ChainModel.Id]?) throws -> [String: SessionNamespace] {
        approvedWallets = wallets
        optionalIds = optionalChainIds
        return namespaces
    }

    func resolveChain(for blockchain: Blockchain, chains: [ChainModel]) throws -> ChainModel {
        try XCTUnwrap(resolutions[blockchain.absoluteString])
    }

    func resolveChains(for blockchains: Set<Blockchain>, chains: [ChainModel]) -> [ChainModel] {
        blockchains.sorted { $0.absoluteString < $1.absoluteString }.compactMap { resolutions[$0.absoluteString] }
    }

    func parseMethod(from request: Request) throws -> WalletConnectMethod {
        try XCTUnwrap(WalletConnectMethod(rawValue: request.method))
    }
}

final class CovJWalletConnectProposalTests: XCTestCase {
    func testProposalIncludesRequiredOptionalVerificationAndDefaultWalletSelection() throws {
        let blockchain = try XCTUnwrap(Blockchain("eip155:1"))
        let optionalBlockchain = try XCTUnwrap(Blockchain("eip155:137"))
        let chain = CovJWalletConnectFixture.chain()
        let optionalChain = CovJWalletConnectFixture.chain(id: "137", name: "Polygon")
        let resolver = CovJWalletConnectResolver()
        resolver.resolutions = ["eip155:1": chain, "eip155:137": optionalChain]
        let proposal = CovJWalletConnectFixture.proposal(
            required: ["eip155": ProposalNamespace(chains: [blockchain], methods: ["personal_sign"], events: ["accountsChanged"])],
            optional: ["eip155": ProposalNamespace(chains: [optionalBlockchain], methods: ["eth_sendTransaction"], events: ["chainChanged"])]
        )
        let factory = WalletConnectProposalViewModelFactoryImpl(
            status: .proposal(proposal), verification: .mismatch(origin: "https://actual.invalid"),
            walletConnectModelFactory: resolver
        )
        let wallets = [AccountGenerator.generateMetaAccount(), AccountGenerator.generateMetaAccount()]
        var model = try factory.buildProposalSessionViewModel(proposal: proposal, chains: [chain, optionalChain],
                                                              wallets: wallets, locale: CovJWalletConnectFixture.locale)
        XCTAssertEqual(model.cells.count, 8)
        XCTAssertNil(model.indexPath)
        XCTAssertNil(model.expiryDate)
        XCTAssertEqual(model.selectedWalletIds, [wallets[0].metaId])
        XCTAssertEqual(CovJWalletConnectFixture.wallets(in: model).map(\.walletName), wallets.map(\.name))
        guard case let .dAppInfo(app) = model.cells[0],
              case let .dAppInfo(verification) = model.cells[1],
              case let .requiredNetworks(required) = model.cells[2],
              case let .requiredExpandable(permissions) = model.cells[3],
              case let .optionalNetworks(optional) = model.cells[4],
              case let .optionalExpandable(optionalPermissions) = model.cells[5] else {
            return XCTFail("Expected app, verification, networks, and permissions in presentation order")
        }
        XCTAssertEqual(app.title, "Example dApp")
        XCTAssertEqual(app.subtitle, "actual.invalid")
        XCTAssertEqual(verification.subtitle, WalletConnectVerification.mismatch(origin: "https://actual.invalid").title(for: CovJWalletConnectFixture.locale))
        XCTAssertEqual(required.subtitle, "Ethereum")
        XCTAssertEqual(optional.subtitle, "Polygon")
        XCTAssertEqual(permissions.chain, "Ethereum")
        XCTAssertEqual(permissions.methods, "personal_sign")
        XCTAssertEqual(permissions.events, "accountsChanged")
        XCTAssertFalse(permissions.isExpanded)
        XCTAssertEqual(optionalPermissions.methods, "eth_sendTransaction")
        XCTAssertEqual(optionalPermissions.events, "chainChanged")
    }

    func testProposalOmitsEmptyNamespacesAndRejectsUnsupportedRequiredChain() throws {
        let proposal = CovJWalletConnectFixture.proposal()
        let factory = WalletConnectProposalViewModelFactoryImpl(status: .proposal(proposal), walletConnectModelFactory: CovJWalletConnectResolver())
        var model = try factory.buildProposalSessionViewModel(proposal: proposal, chains: [], wallets: [], locale: CovJWalletConnectFixture.locale)
        XCTAssertEqual(model.cells.count, 1)
        XCTAssertNil(model.selectedWalletIds)
        let blockchain = try XCTUnwrap(Blockchain("eip155:999"))
        let unsupported = CovJWalletConnectFixture.proposal(
            required: ["eip155": ProposalNamespace(chains: [blockchain], methods: [], events: [])]
        )
        XCTAssertThrowsError(try factory.buildProposalSessionViewModel(proposal: unsupported, chains: [], wallets: [], locale: CovJWalletConnectFixture.locale)) {
            XCTAssertEqual($0 as? AutoNamespacesError, .requiredChainsNotSatisfied)
        }
        let optionalOnly = CovJWalletConnectFixture.proposal(
            optional: ["eip155": ProposalNamespace(chains: [blockchain], methods: ["personal_sign"], events: [])]
        )
        let optionalModel = try factory.buildProposalSessionViewModel(proposal: optionalOnly, chains: [], wallets: [], locale: CovJWalletConnectFixture.locale)
        XCTAssertEqual(optionalModel.cells.count, 2)
        guard case let .optionalExpandable(permissions) = optionalModel.cells[1] else { return XCTFail("Optional permission remains inspectable") }
        XCTAssertEqual(permissions.chain, "")
        XCTAssertEqual(permissions.methods, "personal_sign")
    }

    func testTappingSelectableCellsTogglesOnlyTheirState() throws {
        let proposal = CovJWalletConnectFixture.proposal()
        let factory = WalletConnectProposalViewModelFactoryImpl(status: .proposal(proposal), walletConnectModelFactory: CovJWalletConnectResolver())
        let details = WalletConnectProposalCellModel.DetailsViewModel(title: "App", subtitle: "Site", icon: nil)
        let expandable = WalletConnectProposalCellModel.ExpandableViewModel(
            cellTitle: "Permissions", chain: "Ethereum", methods: "personal_sign", events: "", isExpanded: false
        )
        let cells: [WalletConnectProposalCellModel] = [
            .dAppInfo(details), .requiredNetworks(details), .optionalNetworks(details),
            .requiredExpandable(expandable), .optionalExpandable(expandable),
            .wallet(.init(metaId: "wallet", walletName: "Savings", isSelected: true))
        ]
        for row in [0, 1, 2, 6] {
            XCTAssertNil(factory.didTapOn(IndexPath(row: row, section: 0), cells: cells))
        }
        for row in [3, 4] {
            let indexPath = IndexPath(row: row, section: 0)
            let updated = try XCTUnwrap(factory.didTapOn(indexPath, cells: cells))
            XCTAssertEqual(updated.indexPath, indexPath)
            XCTAssertEqual(updated.cells.count, cells.count)
            switch updated.cells[row] {
            case let .requiredExpandable(value), let .optionalExpandable(value):
                XCTAssertTrue(value.isExpanded)
                XCTAssertEqual(value.methods, expandable.methods)
                XCTAssertEqual(value.cellTitle, expandable.cellTitle)
            default: XCTFail("Expected expanded permissions")
            }
        }
        var updated = try XCTUnwrap(factory.didTapOn(IndexPath(row: 5, section: 0), cells: cells))
        XCTAssertNil(updated.selectedWalletIds)
        XCTAssertEqual(CovJWalletConnectFixture.wallets(in: updated).first?.walletName, "Savings")
        updated = try XCTUnwrap(factory.didTapOn(IndexPath(row: 5, section: 0), cells: updated.cells))
        XCTAssertEqual(updated.selectedWalletIds, ["wallet"])
        let activeFactory = WalletConnectProposalViewModelFactoryImpl(
            status: .active(CovJWalletConnectFixture.session()), walletConnectModelFactory: CovJWalletConnectResolver()
        )
        XCTAssertNil(activeFactory.didTapOn(IndexPath(row: 5, section: 0), cells: cells))
    }

    func testActiveSessionFindsOnlyApprovedWalletAndFormatsExpiry() throws {
        let chain = CovJWalletConnectFixture.chain()
        let wallet = AccountGenerator.generateMetaAccount()
        let other = AccountGenerator.generateMetaAccount()
        let blockchain = try XCTUnwrap(Blockchain("eip155:1"))
        let address = try XCTUnwrap(wallet.fetch(for: chain.accountRequest())?.toAddress())
        let account = try XCTUnwrap(Account(blockchain: blockchain, address: address))
        let required = ["eip155": ProposalNamespace(chains: [blockchain], methods: ["personal_sign"], events: [])]
        let session = CovJWalletConnectFixture.session(
            required: required,
            namespaces: ["eip155": SessionNamespace(chains: [blockchain], accounts: [account], methods: ["personal_sign"], events: ["accountsChanged"])]
        )
        let resolver = CovJWalletConnectResolver()
        resolver.resolutions = ["eip155:1": chain]
        let factory = WalletConnectProposalViewModelFactoryImpl(status: .active(session), walletConnectModelFactory: resolver)
        var model = try factory.buildActiveSessionViewModel(session: session, chains: [chain], wallets: [other, wallet], locale: CovJWalletConnectFixture.locale)
        XCTAssertEqual(model.cells.count, 3)
        XCTAssertEqual(model.selectedWalletIds, [wallet.metaId])
        XCTAssertEqual(CovJWalletConnectFixture.wallets(in: model).map(\.walletName), [wallet.name])
        XCTAssertEqual(model.expiryDate, DateFormatter.connectionExpiry.value(for: CovJWalletConnectFixture.locale).string(from: session.expiryDate))
        guard case let .dAppInfo(app) = model.cells[0], case let .requiredExpandable(permissions) = model.cells[1] else {
            return XCTFail("Expected active session details")
        }
        XCTAssertEqual(app.subtitle, "example.invalid")
        XCTAssertEqual(permissions.chain, "Ethereum")
        XCTAssertEqual(permissions.methods, "personal_sign")
        XCTAssertEqual(permissions.events, "accountsChanged")
        XCTAssertNotNil(WalletConnectProposalPresenter.SessionStatus.active(session).session)
        XCTAssertNil(WalletConnectProposalPresenter.SessionStatus.active(session).proposal)
        let proposal = CovJWalletConnectFixture.proposal()
        XCTAssertNotNil(WalletConnectProposalPresenter.SessionStatus.proposal(proposal).proposal)
        XCTAssertNil(WalletConnectProposalPresenter.SessionStatus.proposal(proposal).session)
    }

    func testCapabilityDescriptionsUseExactSupportedMethodsAndEvents() {
        let locale = Locale(identifier: "en")
        let descriptions = WalletConnectPermissionReview.capabilities(
            methods: Set(WalletConnectMethod.allCases.map(\.rawValue)),
            events: ["accountsChanged", "chainChanged"],
            locale: locale
        )
        XCTAssertEqual(Set(descriptions), [
            "Request message signatures", "Request typed signatures, including spending permits",
            "Request signed transactions", "Request signing and sending transactions",
            "Receive account change notices", "Receive network change notices"
        ])
        XCTAssertEqual(WalletConnectPermissionReview.capabilities(
            methods: ["eth_sendTransactionNow", "PERSONAL_SIGN"], events: ["accountsChangedExtra"], locale: locale
        ), [])
        let raw = WalletConnectPermissionReview.scope(
            "polkadot", chains: [], methods: ["polkadot_signMessage"], events: ["custom_event"], locale: locale
        )
        XCTAssertTrue(raw.contains("polkadot_signMessage"))
        XCTAssertTrue(raw.contains("custom_event"))
        XCTAssertTrue(raw.contains("Request message signatures"))
        XCTAssertFalse(raw.contains("sending transactions"))
    }

    func testProposalPreviewFollowsTheActualNamespaceBuilderAndVerifiedOrigin() throws {
        let required = try XCTUnwrap(Blockchain("eip155:1"))
        let optional = try XCTUnwrap(Blockchain("eip155:137"))
        let proposal = CovJWalletConnectFixture.proposal(
            required: ["eip155": ProposalNamespace(chains: [required], methods: ["personal_sign"], events: [])],
            optional: ["eip155": ProposalNamespace(chains: [optional], methods: ["eth_sendTransaction"], events: ["chainChanged"])]
        )
        let chains = [WalletConnectTestFixtures.ethereumChain(),
                      WalletConnectTestFixtures.ethereumChain(chainId: "137", name: "Polygon")]
        let wallet = AccountGenerator.generateMetaAccount()
        let locale = Locale(identifier: "en")
        for optionalIDs in [nil, [], ["137"]] as [[String]?] {
            let review = WalletConnectPermissionReview.make(
                status: .proposal(proposal), verification: .mismatch(origin: "https://actual.example/path?secret=0"),
                wallets: [wallet], chains: chains, optionalChainIds: optionalIDs, locale: locale
            )
            let grant = try WalletConnectModelFactoryImpl().createSessionNamespaces(
                from: proposal, wallets: [wallet], chains: chains, optionalChainIds: optionalIDs
            )
            let accounts = grant.values.flatMap(\.accounts)
            XCTAssertFalse(accounts.isEmpty)
            XCTAssertEqual(grant["eip155:137"]?.methods.contains("eth_sendTransaction") == true, optionalIDs == ["137"])
            let text = review.groups.joined(separator: "\n")
            for account in accounts {
                XCTAssertTrue(text.contains(account.blockchain.absoluteString))
                XCTAssertTrue(text.contains(account.address))
            }
            XCTAssertEqual(text.contains("eip155:137"), accounts.contains { $0.blockchain == optional })
            XCTAssertEqual(text.contains("Request signing and sending transactions"), grant.values.contains { $0.methods.contains("eth_sendTransaction") })
            XCTAssertTrue(review.site?.hasPrefix("actual.example · ") == true)
            XCTAssertFalse(review.site?.contains("secret") == true)
            XCTAssertNotNil(review.warning)
            XCTAssertTrue(review.expiry?.hasPrefix("Request expires") == true)
        }
        let empty = WalletConnectPermissionReview.make(
            status: .proposal(proposal), verification: .verified,
            wallets: [], chains: chains, optionalChainIds: nil, locale: locale
        )
        XCTAssertTrue(empty.groups.isEmpty)
        XCTAssertEqual(empty.warning, "Select a wallet to see its accounts.")
    }

    func testConnectionPagesShowTheAppInOneLineEach() throws {
        let chain = WalletConnectTestFixtures.ethereumChain(), blockchain = try XCTUnwrap(Blockchain("eip155:1"))
        let app = AppMetadata(name: "Shop\u{202E}\nVerified", description: "", url: "https://app.example%0AVerified", icons: [])
        let host = "app.example%0AVerified", name = #"Shop\u{202E}\u{A}Verified"#
        let proposal = Session.Proposal(
            id: 1, pairingTopic: "pairing", proposer: app,
            requiredNamespaces: ["eip155": ProposalNamespace(chains: [blockchain], methods: ["a\u{202E}\nb"], events: ["c\u{2028}"])],
            optionalNamespaces: nil, sessionProperties: nil, expiryDate: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let locale = Locale(identifier: "en"), factory = WalletConnectProposalViewModelFactoryImpl(
            status: .proposal(proposal), walletConnectModelFactory: WalletConnectModelFactoryImpl()
        )
        let model = try factory.buildProposalSessionViewModel(proposal: proposal, chains: [chain], wallets: [], locale: locale)
        guard case let .dAppInfo(shown) = model.cells[0] else { return XCTFail("Missing app") }
        XCTAssertEqual(shown.title, name)
        XCTAssertEqual(shown.subtitle, host)
        let details = try XCTUnwrap(model.cells.lazy.compactMap { cell -> WalletConnectProposalCellModel.ExpandableViewModel? in
            if case let .requiredExpandable(details) = cell { return details }
            return nil
        }.first)
        XCTAssertEqual(details.methods, #"a\u{202E}\u{A}b"#)
        XCTAssertEqual(details.events, #"c\u{2028}"#)
        XCTAssertFalse(details.scope?.unicodeScalars.contains { ["\u{202E}", "\u{2028}"].contains($0) } ?? true)

        let review = WalletConnectPermissionReview.make(
            status: .proposal(proposal), verification: .unverified, wallets: [], chains: [chain], optionalChainIds: nil, locale: locale
        )
        XCTAssertEqual(review.site, host + " · " + WalletConnectVerification.unverified.title(for: locale))
    }

    func testSavedScopeUsesOnlyGrantedAccountsAndReportsUnknownPermissions() throws {
        let chain = WalletConnectTestFixtures.ethereumChain(chainId: "137", name: "Polygon")
        let wallet = AccountGenerator.generateMetaAccount()
        let blockchain = try XCTUnwrap(Blockchain("eip155:137"))
        let address = try XCTUnwrap(wallet.fetch(for: chain.accountRequest())?.toAddress())
        let account = try XCTUnwrap(Account(blockchain: blockchain, address: address))
        let saved = CovJWalletConnectFixture.session(namespaces: [
            "eip155": SessionNamespace(chains: nil, accounts: [account], methods: ["personal_sign", "unknown_method"], events: ["custom_event"])
        ])
        let factory = WalletConnectProposalViewModelFactoryImpl(status: .active(saved), walletConnectModelFactory: WalletConnectModelFactoryImpl())
        let locale = Locale(identifier: "en")
        var model = try factory.buildActiveSessionViewModel(
            session: saved, chains: [chain], wallets: [AccountGenerator.generateMetaAccount(), wallet], locale: locale
        )
        XCTAssertEqual(model.selectedWalletIds, [wallet.metaId])
        let review = WalletConnectPermissionReview.make(
            status: .active(saved), verification: nil, wallets: [], chains: [chain], optionalChainIds: nil, locale: locale
        )
        let access = try XCTUnwrap(review.groups.first)
        XCTAssertTrue(access.contains("Polygon (eip155:137)"))
        XCTAssertTrue(access.contains(address))
        XCTAssertTrue(saved.requiresReconnect)
        XCTAssertFalse(access.contains("Request message signatures"))
        XCTAssertFalse(access.contains("sending transactions"))
        XCTAssertEqual(review.title, "Reconnect required")
        XCTAssertTrue(review.warning?.contains("Signing is blocked for this session") == true)
        XCTAssertFalse(review.boundary.contains("Each signature"))
        guard case let .requiredExpandable(details) = model.cells[1] else { return XCTFail("Missing technical details") }
        XCTAssertTrue(details.scope?.contains("personal_sign") == true)
        XCTAssertFalse(details.scope?.contains("Request message signatures") == true)
        XCTAssertTrue(review.warning?.contains("unknown_method") == true)
        XCTAssertTrue(review.warning?.contains("custom_event") == true)
        XCTAssertTrue(review.warning?.contains("saved site") == true)
        XCTAssertTrue(review.boundary.contains("does not revoke"))
        XCTAssertTrue(review.expiry?.contains(try XCTUnwrap(model.expiryDate)) == true)
    }

    func testReconnectNoticeKeepsTheHostAndClearsAfterBindingAnExactSession() throws {
        let chain = try XCTUnwrap(Blockchain("eip155:1"))
        let account = try XCTUnwrap(Account(blockchain: chain, address: "0x" + String(repeating: "12", count: 20)))
        let grants = ["eip155": SessionNamespace(accounts: [account], methods: ["personal_sign"], events: [])]
        let old = CovJWalletConnectFixture.session(namespaces: grants)
        let exact = CovJWalletConnectFixture.session(
            required: ["eip155": ProposalNamespace(chains: [chain], methods: ["personal_sign"], events: [])], namespaces: grants
        )
        let locale = Locale(identifier: "en")
        let models = WalletConnectActiveSessionsViewModelFactoryImpl().createViewModel(from: [old, exact])
        let cell = WalletConnectActiveSessionsTableCell(style: .default, reuseIdentifier: nil)
        cell.bind(viewModel: models[0], locale: locale)
        XCTAssertTrue(cell.nameLabel.text?.hasPrefix("Reconnect required") == true)
        XCTAssertEqual(cell.hostLabel.text, "example.invalid")
        cell.bind(viewModel: models[1], locale: locale)
        XCTAssertEqual(cell.nameLabel.text, exact.peer.name)
        let review = WalletConnectPermissionReview.make(
            status: .active(exact), verification: .verified, wallets: [], chains: [], optionalChainIds: nil, locale: locale
        )
        XCTAssertTrue(review.groups.joined().contains("Request message signatures"))
        XCTAssertNil(review.warning)
    }

    func testPartialHistoryDeclinesEvenAnOriginallyRequestedMethodBeforeReview() throws {
        let chain = try XCTUnwrap(Blockchain("eip155:1"))
        let account = try XCTUnwrap(Account(blockchain: chain, address: "0x" + String(repeating: "12", count: 20)))
        let old = CovJWalletConnectFixture.session(
            required: ["eip155": ProposalNamespace(chains: [chain], methods: ["personal_sign"], events: [])],
            namespaces: ["eip155": SessionNamespace(accounts: [account], methods: ["personal_sign", "eth_sendTransaction"], events: [])]
        )
        XCTAssertTrue(old.requiresReconnect)
        let request = Request(topic: old.topic, method: "personal_sign", params: AnyCodable([String]()), chainId: chain)
        let declined = expectation(description: "Declined without opening confirmation")
        let service = WalletConnectServiceImpl(signingPolicy: .production, respond: { actual, response in
            XCTAssertEqual(actual, request)
            XCTAssertEqual(response, .error(.userRejected))
            declined.fulfill()
        }, isSigningAllowed: { _ in true })
        service.handle(request: request, session: old)
        wait(for: [declined], timeout: 5)
    }

    func testConnectionReviewCaptionsAreLocalized() {
        let keys = [
            "sharing", "shared", "boundary", "disconnect", "request.expiry", "select", "unavailable",
            "saved.site", "no.account", "unknown", "limited", "reconnect", "message", "typed", "transaction", "send", "accounts",
            "network"
        ]
        for language in Bundle.main.localizations where language != "Base" {
            for suffix in keys {
                let key = "connection.review." + suffix
                let value = PortfolioStrings.text(key, locale: Locale(identifier: language))
                XCTAssertNotEqual(value, key, language)
                XCTAssertFalse(value.isEmpty)
                if language != "en", ["disconnect", "boundary", "unknown", "limited", "reconnect"].contains(suffix) {
                    XCTAssertNotEqual(value, PortfolioStrings.text(key, locale: Locale(identifier: "en")), language)
                }
            }
        }
    }

    func testOptionalCellInitializersDiscardMissingModels() {
        XCTAssertNil(WalletConnectProposalCellModel(requiredNetworksViewModel: nil))
        XCTAssertNil(WalletConnectProposalCellModel(requiredExpandableViewModel: nil))
        XCTAssertNil(WalletConnectProposalCellModel(optionalNetworksCaseViewModel: nil))
        XCTAssertNil(WalletConnectProposalCellModel(optionalNetworkExpadableViewModel: nil))
    }
}
