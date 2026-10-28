import SSFModels
import XCTest
@testable import fearless

struct TransactionDetailsFactoryFixture {
    let asset: AssetModel
    let native: AssetModel
    let chain: ChainModel
    let factory: WalletTransactionDetailsViewModelFactory
    let locale = Locale(identifier: "en_US")

    init(nativeTransfer: Bool = true, hasUtility: Bool = true) {
        native = SendPresenterFixture.chainAsset(chainId: "details", symbol: "NAT", precision: 12).asset
        asset = nativeTransfer ? native : SendPresenterFixture.chainAsset(
            chainId: "details", symbol: "TOK", precision: 2, assetId: "token", utility: false
        ).asset
        var assets: Set<AssetModel> = [asset]
        if hasUtility { assets.insert(native) }
        chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "details",
            paraId: nil,
            name: "Details",
            assets: assets,
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        factory = WalletTransactionDetailsViewModelFactory(
            accountAddress: "reviewed-account",
            assetBalanceFormatterFactory: AssetBalanceFormatterFactory(), asset: asset
        )
    }

    func transaction(
        _ type: String = TransactionType.outgoing.rawValue,
        status: AssetTransactionStatus = .commited,
        fees: [Decimal] = [Decimal(125) / 1000],
        context: [String: String]? = nil,
        peerName: String? = "counterparty"
    ) -> AssetTransactionData {
        AssetTransactionData(
            transactionId: "tx-17", status: status, assetId: asset.id,
            peerId: "peer-id", peerFirstName: "validator-or-module", peerLastName: "call-name",
            peerName: peerName, details: "42",
            amount: AmountDecimal(value: Decimal(125) / 100),
            fees: fees.enumerated().map { index, value in
                AssetTransactionFee(
                    identifier: "fee-\(index)",
                    assetId: native.id,
                    amount: AmountDecimal(value: value),
                    context: nil
                )
            }, timestamp: 1_700_000_000, type: type, reason: nil, context: context
        )
    }

    func model(_ transaction: AssetTransactionData) -> WalletTransactionDetailsViewModel? {
        factory.buildViewModel(transaction: transaction, locale: locale, chain: chain)
    }

    func transfer(_ transaction: AssetTransactionData) throws -> TransferTransactionDetailsViewModel {
        try XCTUnwrap(model(transaction) as? TransferTransactionDetailsViewModel)
    }
}
