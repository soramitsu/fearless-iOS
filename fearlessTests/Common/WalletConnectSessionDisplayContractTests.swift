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
        XCTAssertEqual(model.wallet.metaId, f.second.metaId)
        XCTAssertEqual(model.walletViewModel.walletName, f.second.name)
        XCTAssertFalse(model.walletViewModel.isSelected)
    }

    func testReorderingWalletsDoesNotChangeAnExplicitAccountMatch() async throws {
        let f = WCSessionDisplayFixture()
        let address = try f.address(f.first)
        let a = try await f.model(address: address, wallets: [f.first, f.second])
        let b = try await f.model(address: address, wallets: [f.second, f.first])
        XCTAssertEqual(a.wallet.metaId, f.first.metaId)
        XCTAssertEqual(b.wallet.metaId, f.first.metaId)
    }

    func testMissingPayloadAddressCannotSelectAWalletWithoutThatChainAccount() async throws {
        let f = WCSessionDisplayFixture()
        let absent = WCSessionDisplayFixture.wallet(id: "missing", byte: 0x33, substrate: false)
        XCTAssertNil(absent.fetch(for: f.chain.accountRequest()))
        do { _ = try await f.model(address: nil, wallets: [absent]); XCTFail("A missing requested account must never match a missing wallet account") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
    }

    func testMissingPayloadAddressCannotSelectAValidWalletEither() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: nil); XCTFail("No account was requested") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
    }

    func testUnrelatedSubstrateAddressFailsWithoutSubstitutingSelectedWallet() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.second), wallets: [f.first]); XCTFail("Unrelated account") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
    }

    func testEmptyWalletInventoryCannotProduceAConfirmationModel() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.first), wallets: []); XCTFail("No wallet") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
    }

    func testSubstrateAccountMatchingDoesNotFoldCaseInBase58Address() async throws {
        let f = WCSessionDisplayFixture()
        let exact = try f.address(f.first)
        let changed = exact.lowercased()
        XCTAssertNotEqual(exact, changed)
        do { _ = try await f.model(address: changed); XCTFail("SS58 account identifiers are case sensitive") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
    }

    func testEthereumHexAddressMatchingStillAcceptsCaseDifferences() async throws {
        let f = WCSessionDisplayFixture(ethereum: true)
        let address = try f.address(f.first)
        XCTAssertTrue(address.hasPrefix("0x"))
        let upperDigits = "0x" + address.dropFirst(2).uppercased()
        let model = try await f.model(address: upperDigits)
        XCTAssertEqual(model.wallet.metaId, f.first.metaId)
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
        XCTAssertEqual(model.wallet.metaId, f.second.metaId)
        XCTAssertEqual(model.payload.address, upperDigits)
        XCTAssertEqual(f.payloadFactory.calls.count, 1)
        let call = try XCTUnwrap(f.payloadFactory.calls.first)
        XCTAssertEqual(call.method, .polkadotSignMessage)
        XCTAssertEqual(call.chain, f.chain.chainId)
        XCTAssertEqual(call.request.chainId.absoluteString, f.blockchain)
    }

    func testUnknownMethodStopsBeforePayloadFactoryReceivesARequest() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.first), method: "unsupported_method"); XCTFail("Unknown method") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
        XCTAssertTrue(f.payloadFactory.calls.isEmpty)
    }

    func testUnresolvedChainStopsBeforePayloadFactoryReceivesARequest() async throws {
        let f = WCSessionDisplayFixture()
        do { _ = try await f.model(address: f.address(f.first), chains: []); XCTFail("Missing chain") }
        catch { XCTAssertTrue(error is AutoNamespacesError) }
        XCTAssertTrue(f.payloadFactory.calls.isEmpty)
    }

    func testPayloadFactoryFailureRemainsTheOriginalError() async throws {
        let f = WCSessionDisplayFixture()
        f.payloadFactory.failure = WCSessionDisplayFailure.unavailablePayload
        do { _ = try await f.model(address: f.address(f.first)); XCTFail("Payload failure") }
        catch { XCTAssertEqual(error as? WCSessionDisplayFailure, .unavailablePayload) }
        XCTAssertEqual(f.payloadFactory.calls.count, 1)
    }

    func testActualMethodAndChainResolutionReachThePayloadFactoryOnce() async throws {
        let f = WCSessionDisplayFixture()
        _ = try await f.model(address: f.address(f.first))
        let call = try XCTUnwrap(f.payloadFactory.calls.first)
        XCTAssertEqual(f.payloadFactory.calls.count, 1)
        XCTAssertEqual(call.method, .polkadotSignMessage)
        XCTAssertEqual(call.chain, f.chain.chainId)
        XCTAssertEqual(call.request.topic, "fixture-session")
        XCTAssertEqual(try call.request.params.get(String.self), "public request bytes")
    }

    func testOpaquePayloadAndDisplayRepresentationArePreserved() async throws {
        let f = WCSessionDisplayFixture()
        let address = try f.address(f.first)
        let model = try await f.model(address: address)
        XCTAssertEqual(model.payload.address, address)
        XCTAssertEqual(try model.payload.payload.get(String.self), "public opaque payload")
        XCTAssertEqual(model.payload.stringRepresentation, "Message: hello 👋")
        XCTAssertEqual(model.payload.txDetails.stringValue, "reviewed details")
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
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorGreen()))
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorStrokeGray()))
    }

    func testNegativeDayChangeKeepsLossSignAndAbsoluteCurrencyMagnitude() async throws {
        let f = WCSessionDisplayFixture()
        let row = try await f.model(address: f.address(f.first), balances: [f.first.metaId: f.balance(change: -Decimal(2) / 100, delta: -Decimal(35) / 10)]).walletViewModel
        let change = try XCTUnwrap(row.dayChange)
        XCTAssertEqual(change.string, "-2% ($3.5)")
        XCTAssertEqual(try XCTUnwrap(change.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor), try XCTUnwrap(R.color.colorRed()))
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

    func testPreparingConfirmationDoesNotFetchScoreOrWriteSettings() async throws {
        let f = WCSessionDisplayFixture()
        let model = try await f.model(address: f.address(f.first))
        let score = try XCTUnwrap(model.walletViewModel.accountScoreViewModel)
        XCTAssertEqual(score.address, "0x" + String(repeating: "ab", count: 20))
        XCTAssertTrue(score.scoringEnabled)
        XCTAssertTrue(f.fetcher.requests.isEmpty)
        XCTAssertEqual(f.settings.writes, 0)
    }
}

private enum WCSessionDisplayFailure: Error, Equatable { case unavailablePayload }

@MainActor
private final class WCSessionDisplayFixture {
    let first = WCSessionDisplayFixture.wallet(id: "first", byte: 0xab)
    let second = WCSessionDisplayFixture.wallet(id: "second", byte: 0xcd)
    let chain: ChainModel
    let blockchain: String
    let method: String
    let payloadFactory = WCSessionDisplayPayloadFactory()
    let settings = WCSessionDisplaySettings()
    let fetcher = WCSessionDisplayStatistics()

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
        let object: [String: Any] = ["topic": "fixture-session", "pairingTopic": "pair", "peer": ["name": "Fixture", "description": "Local test", "url": url, "icons": []], "requiredNamespaces": [:], "namespaces": [:], "expiryDate": 0]
        return try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func balance(total: Decimal = 12, change: Decimal = 0, delta: Decimal = 0, currency: Currency = .defaultCurrency()) -> WalletBalanceInfo {
        WalletBalanceInfo(totalFiatValue: total, enabledAssetFiatBalance: 9999, dayChangePercent: change,
            dayChangeValue: delta, currency: currency, prices: [], accountInfos: [:])
    }

    func model(address: String?, wallets: [fearless.MetaAccountModel]? = nil, chains: [ChainModel]? = nil,
               method override: String? = nil, session: Session? = nil, balances: WalletBalanceInfos? = nil,
               locale: Locale = Locale(identifier: "en_US")) async throws -> WalletConnectSessionViewModel {
        payloadFactory.value = WalletConnectPayload(address: address, payload: AnyCodable("public opaque payload"),
            stringRepresentation: "Message: hello 👋", txDetails: .stringValue("reviewed details"))
        let request = try Request(topic: "fixture-session", method: override ?? method, params: AnyCodable("public request bytes"),
            chainId: XCTUnwrap(Blockchain(blockchain)), ttl: 300)
        let factory = WalletConnectSessionViewModelFactoryImpl(request: request, session: session,
            walletConnectModelFactory: WalletConnectModelFactoryImpl(), walletConnectPayloaFactory: payloadFactory,
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory(), accountScoreFetcher: fetcher, settings: settings)
        return try await factory.buildViewModel(wallets: wallets ?? [first], chains: chains ?? [chain], balanceInfo: balances, locale: locale)
    }
}

private final class WCSessionDisplayPayloadFactory: WalletConnectPayloadFactory {
    var value: WalletConnectPayload?
    var failure: Error?
    var calls: [(request: Request, method: WalletConnectMethod, chain: String)] = []
    func createTransactionPayload(request: Request, method: WalletConnectMethod, chain: ChainModel) async throws -> WalletConnectPayload {
        calls.append((request, method, chain.chainId))
        if let failure { throw failure }
        return try XCTUnwrap(value)
    }
}

private final class WCSessionDisplayStatistics: AccountStatisticsFetching {
    var requests: [String] = []
    func subscribeForStatistics(address: String) async throws -> AsyncThrowingStream<AccountStatisticsResponse, Error> {
        requests.append(address)
        return AsyncThrowingStream { $0.finish() }
    }
    func fetchStatistics(address: String) async throws -> AccountStatisticsResponse? {
        requests.append(address)
        return nil
    }
}

private final class WCSessionDisplaySettings: SettingsManagerProtocol {
    private var values: [String: Any] = [:]
    var writes = 0
    func set(value: Bool, for key: String) { set(anyValue: value, for: key) }
    func set(value: Int, for key: String) { set(anyValue: value, for: key) }
    func set(value: Double, for key: String) { set(anyValue: value, for: key) }
    func set(value: String, for key: String) { set(anyValue: value, for: key) }
    func set(value: Data, for key: String) { set(anyValue: value, for: key) }
    func set(anyValue: Any, for key: String) { values[key] = anyValue; writes += 1 }
    func bool(for key: String) -> Bool? { values[key] as? Bool }
    func integer(for key: String) -> Int? { values[key] as? Int }
    func double(for key: String) -> Double? { values[key] as? Double }
    func string(for key: String) -> String? { values[key] as? String }
    func data(for key: String) -> Data? { values[key] as? Data }
    func anyValue(for key: String) -> Any? { values[key] }
    func removeValue(for key: String) { values.removeValue(forKey: key); writes += 1 }
    func removeAll() { values.removeAll(); writes += 1 }
}
