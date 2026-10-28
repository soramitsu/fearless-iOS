import Foundation

import SoraFoundation
import SSFModels

protocol TransactionDetailsViewModelBuilding {
    func buildViewModel(
        transaction: AssetTransactionData,
        locale: Locale,
        chain: ChainModel
    ) -> WalletTransactionDetailsViewModel?
}

class WalletTransactionDetailsViewModelFactory: TransactionDetailsViewModelBuilding {
    let accountAddress: String
    let assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol
    let asset: AssetModel

    init(
        accountAddress: String,
        assetBalanceFormatterFactory: AssetBalanceFormatterFactoryProtocol,
        asset: AssetModel
    ) {
        self.assetBalanceFormatterFactory = assetBalanceFormatterFactory
        self.asset = asset
        self.accountAddress = accountAddress
    }

    func buildViewModel(
        transaction: AssetTransactionData,
        locale: Locale,
        chain: ChainModel
    ) -> WalletTransactionDetailsViewModel? {
        guard let type = TransactionType(rawValue: transaction.type) else { return nil }
        let context = makeContext(transaction: transaction, type: type, locale: locale, chain: chain)
        switch type {
        case .incoming, .outgoing, .swap, .bridge:
            return transfer(context)
        case .reward:
            return reward(context)
        case .slash:
            return slash(context)
        case .extrinsic:
            return extrinsic(context)
        case .unused:
            return nil
        }
    }

    private func makeContext(
        transaction: AssetTransactionData, type: TransactionType, locale: Locale, chain: ChainModel
    ) -> DetailsContext {
        var hash = transaction.transactionId
        if let reefBlockHash = transaction.context?["reefBlockHash"] {
            let trimmed = reefBlockHash.hasPrefix("0x") ? reefBlockHash.dropFirst(2).prefix(5) : reefBlockHash.prefix(5)
            hash = [hash, String(trimmed)].joined(separator: "-")
        }
        let status: String
        let icon: UIImage?
        switch transaction.status {
        case .pending:
            status = R.string.localizable.transactionStatusPending(preferredLanguages: locale.rLanguages)
            icon = R.image.iconPending()
        case .commited:
            status = R.string.localizable.transactionStatusCompleted(preferredLanguages: locale.rLanguages)
            icon = R.image.iconValid()
        case .rejected:
            status = R.string.localizable.transactionStatusFailed(preferredLanguages: locale.rLanguages)
            icon = R.image.iconTxFailed()
        }
        let date = Date(timeIntervalSince1970: TimeInterval(transaction.timestamp))
        let utilityAsset = chain.utilityChainAssets().first?.asset
        let tokenFormatter = assetBalanceFormatterFactory
            .createTokenFormatter(for: asset.displayInfo, usageCase: .detailsCrypto).value(for: locale)
        let feeFormatter = utilityAsset.map {
            assetBalanceFormatterFactory.createFeeTokenFormatter(for: $0.displayInfo, usageCase: .detailsCrypto)
                .value(for: locale)
        }
        let fee = transaction.fees.map(\.amount.decimalValue).reduce(0, +)
        let total = utilityAsset?.id == asset.id
            ? tokenFormatter.stringFromDecimal(transaction.amount.decimalValue + fee) : nil
        return DetailsContext(
            transaction: transaction, type: type, hash: hash, status: status, icon: icon,
            date: DateFormatter.txDetails.value(for: locale).string(from: date),
            amount: tokenFormatter.stringFromDecimal(transaction.amount.decimalValue),
            fee: feeFormatter?.stringFromDecimal(fee), total: total
        )
    }

    private func transfer(_ context: DetailsContext) -> TransferTransactionDetailsViewModel {
        let transaction = context.transaction
        let peer = transaction.peerName ?? transaction.peerId
        let sign = context.type == .incoming ? "+" : context.type == .outgoing ? "-" : ""
        return TransferTransactionDetailsViewModel(
            transaction: transaction, transactionType: context.type, extrinsicHash: context.hash,
            status: context.status, dateString: context.date,
            from: context.type == .outgoing ? accountAddress : peer,
            to: context.type == .incoming ? accountAddress : peer,
            amount: context.amount.map { sign + $0 }, fee: context.fee, total: context.total,
            statusIcon: context.icon
        )
    }

    private func reward(_ context: DetailsContext) -> RewardTransactionDetailsViewModel {
        RewardTransactionDetailsViewModel(
            transaction: context.transaction, transactionType: context.type, extrinsicHash: context.hash,
            status: context.status, dateString: context.date, era: context.transaction.details,
            reward: context.amount, validator: context.transaction.peerFirstName, statusIcon: context.icon
        )
    }

    private func slash(_ context: DetailsContext) -> SlashTransactionDetailsViewModel {
        SlashTransactionDetailsViewModel(
            transaction: context.transaction, transactionType: context.type, extrinsicHash: context.hash,
            status: context.status, dateString: context.date, era: context.transaction.details,
            slash: context.amount, validator: context.transaction.peerFirstName, statusIcon: context.icon
        )
    }

    private func extrinsic(_ context: DetailsContext) -> ExtrinsicTransactionDetailsViewModel {
        ExtrinsicTransactionDetailsViewModel(
            transaction: context.transaction, transactionType: context.type, extrinsicHash: context.hash,
            status: context.status, dateString: context.date,
            module: context.transaction.peerFirstName, call: context.transaction.peerLastName,
            statusIcon: context.icon, sender: context.transaction.peerId, fee: context.fee
        )
    }
}

private struct DetailsContext {
    let transaction: AssetTransactionData
    let type: TransactionType
    let hash: String
    let status: String
    let icon: UIImage?
    let date: String
    let amount: String?
    let fee: String?
    let total: String?
}
