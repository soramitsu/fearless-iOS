import XCTest
import UIKit
import FearlessWalletConnect
import SoraKeystore
import SSFModels
import SSFUtils
@testable import fearless

@MainActor
final class WalletConnectSessionDisplayContractTests: XCTestCase {
    func testExactSubstrateAccountSelectsRequestedWalletInsteadOfFirstWallet() async throws {
        let f = WCSessionDisplayFixture()
        let model = try await f.model(address: f.address(f.second), wallets: [f.first, f.second])
        XCTAssertEqual(model.signingRequest.wallet.metaId, f.second.metaId)
        XCTAssertEqual(model.walletViewModel.walletName, f.second.name)
        XCTAssertFalse(model.walletViewModel.isSelected)
    }

    func testReorderingWalletsDoesNotChangeAnExplicitAccountMatch() async throws {
        let f = WCSessionDisplayFixture()
        let address = try f.address(f.first)
        let a = try await f.model(address: address, wallets: [f.first, f.second])
        let b = try await f.model(address: address, wallets: [f.second, f.first])
        XCTAssertEqual(a.signingRequest.wallet.metaId, f.first.metaId)
        XCTAssertEqual(b.signingRequest.wallet.metaId, f.first.metaId)
    }

    func testMissingPayloadAddressCannotSelectAWalletWithoutThatChainAccount() async throws {
        let f = WCSessionDisplayFixture()
        let absent = WCSessionDisplayFixture.wallet(id: "missing", byte: 0x33, substrate: false)
        XCTAssertNil(absent.fetch(for: f.chain.accountRequest()))
        do { _ = try await f.model(address: nil, wallets: [absent]); XCTFail("A missing requested account must never match a missing wallet account") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .unsupported) }
    }

    func testMissingPayloadAddressCannotSelectAValidWalletEither() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: nil); XCTFail("No account was requested") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .unsupported) }
    }

    func testUnrelatedSubstrateAddressFailsWithoutSubstitutingSelectedWallet() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.second), wallets: [f.first]); XCTFail("Unrelated account") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .accountNotApproved) }
    }

    func testEmptyWalletInventoryCannotProduceAConfirmationModel() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.first), wallets: []); XCTFail("No wallet") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .accountNotApproved) }
    }

    func testSubstrateAccountMatchingDoesNotFoldCaseInBase58Address() async throws {
        let f = WCSessionDisplayFixture()
        let exact = try f.address(f.first)
        let changed = exact.lowercased()
        XCTAssertNotEqual(exact, changed)
        do { _ = try await f.model(address: changed); XCTFail("SS58 account identifiers are case sensitive") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .accountNotApproved) }
    }

    func testEthereumHexAddressMatchingStillAcceptsCaseDifferences() async throws {
        let f = WCSessionDisplayFixture(ethereum: true)
        let address = try f.address(f.first)
        XCTAssertTrue(address.hasPrefix("0x"))
        let upperDigits = "0x" + address.dropFirst(2).uppercased()
        let model = try await f.model(address: upperDigits)
        XCTAssertEqual(model.signingRequest.wallet.metaId, f.first.metaId)
    }

    func testEvmSubstrateHexAccountMatchesCaseDifferencesWithinPolkadotNamespace() async throws {
        let f = WCSessionDisplayFixture(evmSubstrate: true)
        XCTAssertEqual(f.chain.chainBaseType, .substrate)
        XCTAssertTrue(f.chain.isEthereumBased)
        XCTAssertEqual(f.blockchain, "polkadot:" + String(repeating: "a", count: 32))
        let address = try f.address(f.second)
        XCTAssertTrue(address.hasPrefix("0x"))
        let upperDigits = "0x" + address.dropFirst(2).uppercased()
        XCTAssertNotEqual(address, upperDigits)
        let model = try await f.model(address: upperDigits, wallets: [f.first, f.second])
        XCTAssertEqual(model.signingRequest.wallet.metaId, f.second.metaId)
        XCTAssertEqual(model.signingRequest.method, .polkadotSignMessage)
        XCTAssertEqual(model.signingRequest.chain.chainId, f.chain.chainId)
        XCTAssertEqual(model.signingRequest.request.chainId.absoluteString, f.blockchain)
        XCTAssertEqual(model.messagePreview, "hello 👋")
    }

    func testUnknownMethodStopsBeforeReview() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.first), method: "unsupported_method"); XCTFail("Unknown method") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .unsupported) }
    }

    func testUnresolvedChainStopsBeforeReview() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.first), chains: []); XCTFail("Missing chain") }
        catch { XCTAssertEqual(error as? WalletConnectRequestError, .networkMismatch) }
    }

    func testMissingSessionDoesNotInventADappHost() async throws {
        let f = WCSessionDisplayFixture()
        let model = try await f.model(address: f.address(f.first))
        XCTAssertNil(model.dApp)
    }

    func testSessionDisplaysOnlyPeerHostWithoutPathOrCredentials() async throws {
        let f = WCSessionDisplayFixture()
        let session = try f.session(url: "https://reader:public@dapp.example.invalid/path?q=value#fragment")
        let model = try await f.model(address: f.address(f.first), session: session)
        XCTAssertEqual(model.dApp, "dapp.example.invalid")
    }

    func testHostlessPeerMetadataDoesNotInventAHostname() async throws {
        let f = WCSessionDisplayFixture()
        let model = try await f.model(address: f.address(f.first), session: f.session(url: "relative/path"))
        XCTAssertNil(model.dApp)
    }

    func testMissingBalanceStaysUnknownRatherThanFabricatedZero() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first)).walletViewModel
        XCTAssertNil(row.fiatBalance)
        XCTAssertNil(row.dayChange)
    }

    func testBalanceForAnotherWalletIsNotDisplayedOnRequestedWallet() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first), balances: [f.second.metaId: f.balance(total: 999)]).walletViewModel
        XCTAssertNil(row.fiatBalance)
        XCTAssertNil(row.dayChange)
    }

    func testKnownZeroBalanceRemainsDistinctFromUnavailableBalance() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first), balances: [f.first.metaId: f.balance(total: 0)]).walletViewModel
        XCTAssertEqual(row.fiatBalance, "$0")
        XCTAssertNotNil(row.dayChange)
    }

    func testTotalBalanceUsesItsCurrencyAndLocaleInsteadOfEnabledSubtotal() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first), balances: [f.first.metaId: f.balance(total: Decimal(125) / 10, currency: .euro())], locale: Locale(identifier: "de_DE")).walletViewModel
        XCTAssertEqual(row.fiatBalance, "€12,5")
    }

    func testPositiveDayChangePreservesSignAmountAndSemanticColors() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first), balances: [f.first.metaId: f.balance(change: Decimal(2) / 100, delta: Decimal(35) / 10)]).walletViewModel
        let change = try XCTUnwrap(row.dayChange)
        XCTAssertEqual(change.string, "+2% ($3.5)")
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor), FWSunlit.Palette.priceUp)
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorStrokeGray()))
    }

    func testNegativeDayChangeKeepsLossSignAndAbsoluteCurrencyMagnitude() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first), balances: [f.first.metaId: f.balance(change: -Decimal(2) / 100, delta: -Decimal(35) / 10)]).walletViewModel
        let change = try XCTUnwrap(row.dayChange)
        XCTAssertEqual(change.string, "-2% ($3.5)")
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor), FWSunlit.Palette.priceDown)
    }

    func testWarningContainsTheFullRiskMessageAndDistinctHeadingStyle() async throws {
        let f = WCSessionDisplayFixture()
        let model = try await f.model(address: f.address(f.first))
        let warning = try XCTUnwrap(model.warning)
        XCTAssertEqual(warning.string, "WARNING: Signing this message can have dangerous side effect. Only sign message from sites you fully trust with your entire account.")
        XCTAssertEqual(try XCTUnwrap(warning.attribute(.font, at: 0, effectiveRange: nil) as? UIFont), UIFont.h6Title)
        XCTAssertEqual(try XCTUnwrap(warning.attribute(.font, at: 9, effectiveRange: nil) as? UIFont), UIFont.p2Paragraph)
        let headingColor = try XCTUnwrap(warning.attribute(.foregroundColor, at: 0, effectiveRange: nil))
        XCTAssertTrue(CFEqual(headingColor as CFTypeRef, try XCTUnwrap(R.color.colorOrange()).cgColor))
        let bodyColor = try XCTUnwrap(warning.attribute(.foregroundColor, at: 9, effectiveRange: nil))
        XCTAssertTrue(CFEqual(bodyColor as CFTypeRef, try XCTUnwrap(R.color.colorStrokeGray()).cgColor))
    }
}


@MainActor
private final class WCSessionDisplayFixture {
    let first = WCSessionDisplayFixture.wallet(id: "first", byte: 0xab)
    let second = WCSessionDisplayFixture.wallet(id: "second", byte: 0xcd)
    let chain: ChainModel
    let blockchain: String
    let method: String

    init(ethereum: Bool = false, evmSubstrate: Bool = false) {
        chain = ChainModel(rank: nil, disabled: false, chainId: ethereum ? "1" : String(repeating: "a", count: 64),
            parentId: nil, paraId: nil, name: ethereum ? "Ethereum fixture" : "Substrate fixture", xcm: nil,
            nodes: [], addressPrefix: 42, types: nil, icon: URL(string: "https://example.invalid/icon.png")!,
            options: ethereum ? [.ethereum] : (evmSubstrate ? [.ethereumBased] : nil), externalApi: nil, selectedNode: nil, customNodes: nil,
            iosMinAppVersion: nil, identityChain: nil)
        blockchain = ethereum ? "eip155:1" : "polkadot:" + String(repeating: "a", count: 32)
        method = ethereum ? "personal_sign" : "polkadot_signMessage"
    }

    static func wallet(id: String, byte: UInt8, substrate: Bool = true) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(metaId: id, name: "Wallet \(id)", substrateAccountId: substrate ? Data(repeating: byte, count: 32) : nil,
            substrateCryptoType: 0, substratePublicKey: substrate ? Data(repeating: byte, count: 32) : nil,
            ethereumAddress: Data(repeating: byte, count: 20), ethereumPublicKey: Data(repeating: byte, count: 20),
            chainAccounts: [], assetKeysOrder: nil, canExportEthereumMnemonic: false, unusedChainIds: nil,
            selectedCurrency: .defaultCurrency(), networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: [])
    }

    func address(_ wallet: fearless.MetaAccountModel) throws -> String {
        try XCTUnwrap(wallet.fetch(for: chain.accountRequest())?.toAddress())
    }

    func session(url: String) throws -> Session {
        let network = try XCTUnwrap(Blockchain(blockchain))
        let accounts = try [first, second].map { wallet in
            try XCTUnwrap(Account(blockchain: network, address: address(wallet)))
        }
        return Session(topic: "fixture-session", pairingTopic: "pair",
                       peer: CovJWcFixture.metadata(name: "Fixture", url: url),
                       requiredNamespaces: [network.namespace: ProposalNamespace(chains: [network], methods: [method], events: [])],
                       optionalNamespaces: [:], namespaces: [network.namespace: SessionNamespace(
                           accounts: accounts, methods: [method], events: []
                       )], sessionProperties: nil, expiryDate: Date().addingTimeInterval(300))
    }

    func balance(total: Decimal = 12, change: Decimal = 0, delta: Decimal = 0, currency: Currency = .defaultCurrency()) -> WalletBalanceInfo {
        WalletBalanceInfo(totalFiatValue: total, enabledAssetFiatBalance: 9999, dayChangePercent: change,
            dayChangeValue: delta, totalDayChangePercent: change, totalDayChangeValue: delta, currency: currency, prices: [], accountInfos: [:], exclusions: PortfolioExclusions())
    }

    func model(address: String?, wallets: [fearless.MetaAccountModel]? = nil, chains: [ChainModel]? = nil,
               method override: String? = nil, session: Session? = nil, balances: WalletBalanceInfos? = nil,
               locale: Locale = Locale(identifier: "en_US")) async throws -> WalletConnectSessionViewModel {
        let message = "hello 👋"
        let params: AnyCodable
        if chain.chainBaseType == .ethereum {
            params = AnyCodable([message] + (address.map { [$0] } ?? []))
        } else {
            var fields = ["message": message]
            fields["address"] = address
            params = AnyCodable(fields)
        }
        let request = try Request(topic: "fixture-session", method: override ?? method, params: params,
                                  chainId: XCTUnwrap(Blockchain(blockchain)), expiryTimestamp: UInt64(Date().timeIntervalSince1970) + 300)
        let authorized = try self.session(url: "https://fixture.example.invalid")
        let reviewed = try await WalletConnectRequestPreparer().prepare(
            request: request, session: authorized, wallets: wallets ?? [first], chains: chains ?? [chain]
        )
        return WalletConnectSessionViewModelFactoryImpl(
            session: session, verification: .verified, assetBalanceFormatterFactory: AssetBalanceFormatterFactory()
        ).buildViewModel(signingRequest: reviewed, balanceInfo: balances, locale: locale)
    }
}
