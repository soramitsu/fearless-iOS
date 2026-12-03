import Foundation
import RobinHood
import SoraFoundation
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

@MainActor
final class WalletHistoryFactoryContractTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")

    func testEmptyPagePreservesExistingSectionIdentityAndRows() throws {
        let f = HistoryFactoryFixture()
        var sections = try f.sections([f.event(id: "old")])
        let existing = try XCTUnwrap(sections.first)
        let changes = try f.factory.merge(newItems: [], into: &sections, locale: locale)
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(sections.first === existing)
        XCTAssertEqual(sections.first?.items.map(\.transaction.transactionId), ["old"])
    }

    func testSameDayPageAppendsWithExactRowIndicesAndKeepsSectionIdentity() throws {
        let f = HistoryFactoryFixture()
        var sections = try f.sections([f.event(id: "old")])
        let original = try XCTUnwrap(sections.first)
        let changes = try f.factory.merge(newItems: [f.event(id: "one"), f.event(id: "two")], into: &sections, locale: locale)
        XCTAssertEqual(changes.count, 2)
        for (offset, change) in changes.enumerated() {
            guard case let .update(index, itemChange, section) = change,
                  case let .insert(row, item) = itemChange else { return XCTFail("Expected appended row") }
            XCTAssertEqual(index, 0)
            XCTAssertEqual(row, offset + 1)
            XCTAssertEqual(item.transaction.transactionId, offset == 0 ? "one" : "two")
            XCTAssertTrue(section === original)
        }
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(original.items.map(\.transaction.transactionId), ["old", "one", "two"])
    }

    func testNewDayCreatesOneSectionAndLaterSameDayItemUpdatesThatSection() throws {
        let f = HistoryFactoryFixture()
        var sections = try f.sections([f.event(id: "old")])
        let later: Int64 = 1_700_000_000 + 172_800
        let changes = try f.factory.merge(newItems: [f.event(id: "new", timestamp: later), f.event(id: "next", timestamp: later + 1)], into: &sections, locale: locale)
        XCTAssertEqual(changes.count, 2)
        guard case let .insert(index, section) = changes[0] else { return XCTFail("Expected new date section") }
        XCTAssertEqual(index, 1)
        XCTAssertTrue(section === sections[1])
        guard case let .update(updatedIndex, itemChange, updatedSection) = changes[1],
              case let .insert(row, item) = itemChange else { return XCTFail("Expected row in new date section") }
        XCTAssertEqual(updatedIndex, 1)
        XCTAssertEqual(row, 1)
        XCTAssertEqual(item.transaction.transactionId, "next")
        XCTAssertTrue(updatedSection === section)
        XCTAssertNotEqual(sections[0].title, sections[1].title)
        XCTAssertEqual(sections[1].items.count, 2)
    }

    func testMixedPageKeepsExistingSectionIndicesWhenReturningToEarlierDay() throws {
        let f = HistoryFactoryFixture()
        var sections = try f.sections([f.event(id: "old")])
        let changes = try f.factory.merge(newItems: [f.event(id: "new-day", timestamp: 1_700_172_800), f.event(id: "old-day")], into: &sections, locale: locale)
        XCTAssertEqual(changes.count, 2)
        guard case let .update(index, itemChange, section) = changes[1],
              case let .insert(row, _) = itemChange else { return XCTFail("Expected existing section update") }
        XCTAssertEqual(index, 0)
        XCTAssertEqual(row, 1)
        XCTAssertTrue(section === sections[0])
        XCTAssertEqual(sections.map { $0.items.map(\.transaction.transactionId) }, [["old", "old-day"], ["new-day"]])
    }

    func testBridgeAndUnusedEventsDoNotCreateSectionsOrFormattingRequests() throws {
        let f = HistoryFactoryFixture()
        var sections: [WalletTransactionHistorySection] = []
        let changes = try f.factory.merge(newItems: [f.event(type: .bridge), f.event(type: .unused)], into: &sections, locale: locale)
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(sections.isEmpty)
        XCTAssertTrue(f.formatter.requests.isEmpty)
        XCTAssertTrue(f.icons.addresses.isEmpty)
    }

    func testUnsupportedTypeReportsErrorBeforeAddingAnItem() throws {
        let f = HistoryFactoryFixture()
        var sections: [WalletTransactionHistorySection] = []
        XCTAssertThrowsError(try f.factory.merge(newItems: [f.event(rawType: "unsupported-event")], into: &sections, locale: locale)) { error in
            guard case TransactionHistoryViewModelFactoryError.unsupportedType = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertTrue(sections.isEmpty)
        XCTAssertTrue(f.formatter.requests.isEmpty)
    }

    func testIncomingTransferKeepsOriginalTransactionAndPositiveAmount() throws {
        let f = HistoryFactoryFixture()
        let event = f.event(type: .incoming, status: .pending, context: ["source": "retained"])
        let row = try f.row(event)
        XCTAssertEqual(row.transaction, event)
        XCTAssertEqual(row.amountString, "+1.25 TOK")
        XCTAssertTrue(row.incoming)
        XCTAssertEqual(row.status, .pending)
        XCTAssertNil(row.statusIcon)
    }

    func testOutgoingTransferIncludesOnlyFeesInTheTransactionAsset() throws {
        let f = HistoryFactoryFixture(includeFees: true)
        let row = try f.row(f.event(fees: [f.fee("0.25"), f.fee("0.50"), f.fee("100", assetId: "other")]))
        XCTAssertEqual(row.amountString, "-2.00 TOK")
        XCTAssertFalse(row.incoming)
        XCTAssertEqual(f.formatter.values, [Decimal(2)])
    }

    func testOutgoingTransferCanDisplayAmountWithoutFees() throws {
        let f = HistoryFactoryFixture(includeFees: false)
        XCTAssertEqual(try f.row(f.event(fees: [f.fee("0.25")])).amountString, "-1.25 TOK")
        XCTAssertEqual(f.formatter.values, [Decimal(125) / 100])
    }

    func testIncomingTransferNeverAddsOutgoingFees() throws {
        let f = HistoryFactoryFixture(includeFees: true)
        XCTAssertEqual(try f.row(f.event(type: .incoming, fees: [f.fee("50")])).amountString, "+1.25 TOK")
    }

    func testDescriptorLookupAcceptsBackendNameCaseDifferences() throws {
        let f = HistoryFactoryFixture(types: [HistoryFactoryFixture.descriptor("iNcOmInG", income: true)])
        let row = try f.row(f.event(type: .incoming))
        XCTAssertTrue(row.incoming)
        XCTAssertEqual(row.amountString, "+1.25 TOK")
    }

    func testMissingTransferDescriptorUsesOutgoingFallbackWithoutAddingFees() throws {
        let f = HistoryFactoryFixture(includeFees: true, types: [])
        let row = try f.row(f.event(type: .outgoing, fees: [f.fee("10")]))
        XCTAssertFalse(row.incoming)
        XCTAssertEqual(row.amountString, "-1.25 TOK")
    }

    func testNamedPeerUsesFullNameInsteadOfFallbackAddress() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(first: "Ada", last: "Lovelace", peerName: "fallback"))
        XCTAssertTrue(row.address.contains("Ada"))
        XCTAssertTrue(row.address.contains("Lovelace"))
        XCTAssertFalse(row.address.contains("fallback"))
        XCTAssertEqual(f.icons.addresses, [row.address])
    }

    func testSingleNameComponentStillUsesTheNameAndPreservesTheRow() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(last: "Lovelace", peerName: "fallback"))
        XCTAssertTrue(row.address.contains("Lovelace"))
        XCTAssertFalse(row.address.contains("fallback"))
        XCTAssertEqual(row.amountString, "-1.25 TOK")
    }

    func testIconFailureKeepsPeerAddressAndTransactionVisible() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(peerName: "invalid-display-address"))
        XCTAssertEqual(f.icons.addresses, ["invalid-display-address"])
        XCTAssertEqual(row.address, "invalid-display-address")
        XCTAssertNil(row.icon)
        XCTAssertEqual(row.transaction.transactionId, "tx")
    }

    func testAbsentPeerNamesDisplayAnEmptyAddressWithoutDroppingTransaction() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(peerName: nil))
        XCTAssertEqual(row.address, "")
        XCTAssertEqual(f.icons.addresses, [""])
        XCTAssertEqual(row.amountString, "-1.25 TOK")
    }

    func testRejectedTransferRetainsStatusAndFailureIndicator() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(status: .rejected))
        XCTAssertEqual(row.status, .rejected)
        XCTAssertNotNil(row.statusIcon)
        XCTAssertEqual(row.transaction.status, .rejected)
    }

    func testRewardIsIncomeAndDoesNotAddFees() throws {
        let f = HistoryFactoryFixture(includeFees: true)
        let row = try f.row(f.event(type: .reward, fees: [f.fee("10")]))
        XCTAssertEqual(row.amountString, "+1.25 TOK")
        XCTAssertTrue(row.incoming)
        XCTAssertNotNil(row.icon)
        XCTAssertTrue(f.icons.addresses.isEmpty)
    }

    func testSlashIsAnOutgoingLossRatherThanAnIncomingReward() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(type: .slash))
        XCTAssertEqual(row.amountString, "-1.25 TOK")
        XCTAssertFalse(row.incoming)
        XCTAssertNotNil(row.icon)
    }

    func testSlashFeeDisplayIncludesOnlyFeesForTheSlashedAsset() throws {
        let f = HistoryFactoryFixture(includeFees: true)
        let row = try f.row(f.event(type: .slash, fees: [f.fee("0.25"), f.fee("100", assetId: "other")]))
        XCTAssertEqual(row.amountString, "-1.50 TOK")
        XCTAssertFalse(row.incoming)
        XCTAssertEqual(f.formatter.values, [Decimal(15) / 10])
    }

    func testExtrinsicTransferAndContributeDescribeTheFee() throws {
        let f = HistoryFactoryFixture(includeFees: true)
        for call in ["transfer", "contribute"] {
            let row = try f.row(f.event(type: .extrinsic, first: "balances", last: call, fees: [f.fee("0.25")]))
            XCTAssertEqual(row.address, "Balances")
            XCTAssertEqual(row.transactionType, call.capitalized + " fee")
            XCTAssertEqual(row.amountString, "-1.50 TOK")
            XCTAssertFalse(row.incoming)
        }
    }

    func testOtherExtrinsicCallKeepsItsNameWithoutFeeSuffix() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(type: .extrinsic, first: "staking", last: "bond"))
        XCTAssertEqual(row.address, "Staking")
        XCTAssertEqual(row.transactionType, "Bond")
        XCTAssertNotNil(row.icon)
    }

    func testExtrinsicUsesDescriptorDirectionAndStatusIcon() throws {
        let marker = UIImage()
        let f = HistoryFactoryFixture(types: [HistoryFactoryFixture.descriptor("EXTRINSIC", income: true, icon: marker)])
        let row = try f.row(f.event(type: .extrinsic))
        XCTAssertTrue(row.incoming)
        XCTAssertEqual(row.amountString, "+1.25 TOK")
        XCTAssertTrue(row.statusIcon === marker)
    }

    func testExtrinsicWithoutDescriptorOrNamesStillDisplaysOutgoingAmount() throws {
        let f = HistoryFactoryFixture(types: [])
        let row = try f.row(f.event(type: .extrinsic))
        XCTAssertEqual(row.address, "")
        XCTAssertEqual(row.transactionType, "")
        XCTAssertEqual(row.amountString, "-1.25 TOK")
        XCTAssertFalse(row.incoming)
        XCTAssertNil(row.statusIcon)
    }

    func testExtrinsicRetainsChainImageModelWithoutFetchingAnImage() throws {
        let f = HistoryFactoryFixture(chainIcon: URL(string: "https://example.invalid/chain.svg"))
        let row = try f.row(f.event(type: .extrinsic, first: "balances", last: "transfer"))
        XCTAssertNotNil(row.imageViewModel)
        XCTAssertNil(row.icon)
        XCTAssertTrue(f.icons.addresses.isEmpty)
    }

    func testSwapResolvesBothCurrencyIdentifiersAndKeepsTheirDistinctSymbols() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(type: .swap, assetId: "currency-out", peerId: "currency-in", details: "2.5"))
        XCTAssertEqual(row.amountString, "2.50 IN-1.25 OUT")
        XCTAssertEqual(f.formatter.requests, ["OUT", "IN"])
        XCTAssertEqual(f.formatter.values, [Decimal(125) / 100, Decimal(25) / 10])
        XCTAssertNotNil(row.icon)
        XCTAssertTrue(row.incoming)
    }

    func testUnknownSwapCurrenciesKeepAmountsWithoutInventingAssetSymbols() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(type: .swap, assetId: "missing-out", peerId: "missing-in", details: "2.5"))
        XCTAssertEqual(row.amountString, "2.500-1.250")
        XCTAssertTrue(f.formatter.requests.isEmpty)
    }

    func testMalformedSwapInputAmountUsesZeroWhilePreservingReceivedAmount() throws {
        let f = HistoryFactoryFixture()
        let row = try f.row(f.event(type: .swap, assetId: "currency-out", peerId: "currency-in", details: "not-an-amount"))
        XCTAssertEqual(row.amountString, "0.00 IN-1.25 OUT")
        XCTAssertEqual(row.transaction.details, "not-an-amount")
    }

    func testPendingAndRejectedSwapsKeepStatusAndOnlyRejectedHasFailureIcon() throws {
        let f = HistoryFactoryFixture()
        for status in [AssetTransactionStatus.pending, .rejected] {
            let row = try f.row(f.event(type: .swap, status: status))
            XCTAssertEqual(row.transactionType, status.rawValue)
            XCTAssertEqual(row.status, status)
            XCTAssertEqual(row.statusIcon != nil, status == .rejected)
        }
    }

    func testCommittedSwapDisplaysCompletedActionAndOptionalChainImage() throws {
        let f = HistoryFactoryFixture(chainIcon: URL(string: "https://example.invalid/chain.svg"))
        let row = try f.row(f.event(type: .swap, status: .commited))
        XCTAssertEqual(row.status, .commited)
        XCTAssertFalse(row.transactionType.isEmpty)
        XCTAssertNotEqual(row.transactionType, AssetTransactionStatus.commited.rawValue)
        XCTAssertNotNil(row.imageViewModel)
        XCTAssertNil(row.statusIcon)
    }

    func testLocaleIsPassedToTokenFormattingAndDateSections() throws {
        let f = HistoryFactoryFixture()
        var sections: [WalletTransactionHistorySection] = []
        _ = try f.factory.merge(newItems: [f.event()], into: &sections, locale: Locale(identifier: "de_DE"))
        let row = try XCTUnwrap(sections.first?.items.first)
        XCTAssertEqual(row.amountString, "-1,25 TOK")
        XCTAssertEqual(f.formatter.locales, ["de_DE"])
        XCTAssertFalse(row.timeString.isEmpty)
        XCTAssertFalse(try XCTUnwrap(sections.first).title.isEmpty)
    }
}

@MainActor
private final class HistoryFactoryFixture {
    let formatter = HistoryTokenFormatterProbe()
    let icons = HistoryIconFailureProbe()
    let factory: WalletTransactionHistoryViewModelFactory

    init(includeFees: Bool = false, types: [WalletTransactionType]? = nil, chainIcon: URL? = nil) {
        let asset = Self.asset("token", symbol: "TOK", currency: "currency-token")
        let chain = ChainModel(rank: nil, disabled: false, chainId: "history-contract-chain", paraId: nil,
            name: "History contracts", assets: [asset, Self.asset("input", symbol: "IN", currency: "currency-in"), Self.asset("output", symbol: "OUT", currency: "currency-out")],
            xcm: nil, nodes: [], addressPrefix: 42, icon: chainIcon, iosMinAppVersion: nil, identityChain: nil)
        factory = WalletTransactionHistoryViewModelFactory(balanceFormatterFactory: formatter, includesFeeInAmount: includeFees,
            transactionTypes: types ?? [.incoming, .outgoing, Self.descriptor("Reward", income: true), Self.descriptor("Slash", income: false), Self.descriptor("Extrinsic", income: false)],
            chainAsset: ChainAsset(chain: chain, asset: asset), iconGenerator: icons)
    }

    static func descriptor(_ name: String, income: Bool, icon: UIImage? = nil) -> WalletTransactionType {
        WalletTransactionType(backendName: name, displayName: LocalizableResource { _ in name }, isIncome: income, typeIcon: icon)
    }

    static func asset(_ id: String, symbol: String, currency: String) -> AssetModel {
        AssetModel(id: id, name: symbol, symbol: symbol, precision: 12, icon: nil, currencyId: currency,
            existentialDeposit: nil, color: nil, isUtility: id == "token", isNative: id == "token", staking: nil,
            purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil, coingeckoPriceId: nil)
    }

    func event(id: String = "tx", type: TransactionType = .outgoing, rawType: String? = nil,
               status: AssetTransactionStatus = .commited, assetId: String = "token", peerId: String = "peer",
               first: String? = nil, last: String? = nil, peerName: String? = "display-peer", details: String = "2.5",
               fees: [AssetTransactionFee] = [], timestamp: Int64 = 1_700_000_000, context: [String: String]? = nil) -> AssetTransactionData {
        AssetTransactionData(transactionId: id, status: status, assetId: assetId, peerId: peerId, peerFirstName: first,
            peerLastName: last, peerName: peerName, details: details, amount: AmountDecimal(value: Decimal(125) / 100),
            fees: fees, timestamp: timestamp, type: rawType ?? type.rawValue, reason: nil, context: context)
    }

    func fee(_ amount: String, assetId: String = "token") -> AssetTransactionFee {
        AssetTransactionFee(identifier: amount + assetId, assetId: assetId, amount: AmountDecimal(string: amount)!, context: nil)
    }

    func sections(_ events: [AssetTransactionData]) throws -> [WalletTransactionHistorySection] {
        var result: [WalletTransactionHistorySection] = []
        _ = try factory.merge(newItems: events, into: &result, locale: Locale(identifier: "en_US"))
        return result
    }

    func row(_ event: AssetTransactionData) throws -> WalletTransactionHistoryCellViewModel {
        try XCTUnwrap(sections([event]).first?.items.first)
    }
}

private final class HistoryIconFailureProbe: IconGenerating {
    var addresses: [String] = []
    func generateFromAddress(_ address: String) throws -> DrawableIcon {
        addresses.append(address)
        throw URLError(.cannotDecodeContentData)
    }
}

private final class HistoryDecimalProbe: LocalizableDecimalFormatting {
    var locale: Locale!
    let owner: HistoryTokenFormatterProbe
    init(owner: HistoryTokenFormatterProbe) { self.owner = owner }
    func stringFromDecimal(_ value: Decimal) -> String? {
        owner.values.append(value)
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        formatter.usesGroupingSeparator = false
        return formatter.string(from: NSDecimalNumber(decimal: value))
    }
}

private final class HistoryTokenFormatterProbe: AssetBalanceFormatterFactoryProtocol {
    var requests: [String] = []
    var values: [Decimal] = []
    var locales: [String] = []
    private let fallback = AssetBalanceFormatterFactory()
    func createTokenFormatter(for info: AssetBalanceDisplayInfo, usageCase _: NumberFormatterUsageCase) -> LocalizableResource<TokenFormatter> {
        requests.append(info.symbol)
        return LocalizableResource { [self] locale in
            locales.append(locale.identifier)
            let formatter = TokenFormatter(decimalFormatter: HistoryDecimalProbe(owner: self), tokenSymbol: info.symbol, separator: " ", position: .suffix)
            formatter.locale = locale
            return formatter
        }
    }
    func createInputFormatter(for info: AssetBalanceDisplayInfo) -> LocalizableResource<NumberFormatter> { fallback.createInputFormatter(for: info) }
    func createInputFormatter(maximumFractionDigits: Int) -> LocalizableResource<NumberFormatter> { fallback.createInputFormatter(maximumFractionDigits: maximumFractionDigits) }
    func createDisplayFormatter(for info: AssetBalanceDisplayInfo, usageCase: NumberFormatterUsageCase) -> LocalizableResource<LocalizableDecimalFormatting> { fallback.createDisplayFormatter(for: info, usageCase: usageCase) }
    func createFeeTokenFormatter(for info: AssetBalanceDisplayInfo, usageCase: NumberFormatterUsageCase) -> LocalizableResource<TokenFormatter> { fallback.createFeeTokenFormatter(for: info, usageCase: usageCase) }
    func createPlainTokenFormatter(for info: AssetBalanceDisplayInfo, usageCase: NumberFormatterUsageCase) -> LocalizableResource<TokenFormatter> { fallback.createPlainTokenFormatter(for: info, usageCase: usageCase) }
}
