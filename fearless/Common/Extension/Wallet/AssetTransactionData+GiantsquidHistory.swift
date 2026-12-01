import Foundation
import BigInt
import IrohaCrypto
import SSFUtils
import SoraFoundation
import SSFModels

extension AssetTransactionData {
    static func createTransaction(
        transfer: GiantsquidTransfer,
        address: String,
        asset: AssetModel
    ) -> AssetTransactionData {
        let locale = LocalizationManager.shared.selectedLocale
        let dateFormatter = DateFormatter.giantsquidDate
        let date = dateFormatter.value(for: locale).date(from: transfer.timestamp)
        let peerAddress = transfer.from?.id == address ? transfer.to?.id : transfer.from?.id
        let timestamp = Int64(date?.timeIntervalSince1970 ?? 0)
        let amount = Decimal.fromSubstrateAmount(
            BigUInt(string: transfer.amount) ?? 0,
            precision: Int16(asset.precision)
        ) ?? .zero

        let type = transfer.from?.id == address ? TransactionType.outgoing :
            TransactionType.incoming

        let status: AssetTransactionStatus = transfer.success == true ? .commited : .rejected

        return AssetTransactionData(
            transactionId: transfer.identifier,
            status: status,
            assetId: asset.id,
            peerId: "",
            peerFirstName: nil,
            peerLastName: nil,
            peerName: peerAddress,
            details: "",
            amount: AmountDecimal(value: amount),
            fees: [],
            timestamp: timestamp,
            type: type.rawValue,
            reason: nil,
            context: [:]
        )
    }

    private static func giantsquidTransferFees(
        transfer: GiantsquidTransfer,
        asset: AssetModel
    ) -> [AssetTransactionFee] {
        var fees: [AssetTransactionFee] = []

        if let feeAmountString = transfer.feeAmount,
           let feeSubstrateAmount = BigUInt(string: feeAmountString),
           let feeDecimalAmount = Decimal.fromSubstrateAmount(feeSubstrateAmount, precision: Int16(asset.precision)) {
            let fee = AssetTransactionFee(
                identifier: asset.id,
                assetId: asset.id,
                amount: AmountDecimal(value: feeDecimalAmount),
                context: nil
            )

            fees.append(fee)
        }

        if let signedData = transfer.signedData,
           let fee = signedData.fee,
           let partialFee = fee.partialFee,
           let partialFeeDecimal = Decimal.fromSubstrateAmount(partialFee, precision: Int16(asset.precision)) {
            let fee = AssetTransactionFee(
                identifier: asset.id,
                assetId: asset.id,
                amount: AmountDecimal(value: partialFeeDecimal),
                context: nil
            )

            fees.append(fee)
        }
        return fees
    }

    static func createTransaction(
        reward: GiantsquidReward,
        address: String,
        chain: ChainModel,
        asset: AssetModel
    ) -> AssetTransactionData {
        let locale = LocalizationManager.shared.selectedLocale
        let dateFormatter = DateFormatter.giantsquidDate
        let date = dateFormatter.value(for: locale).date(from: reward.timestamp)
        let timestamp = Int64(date?.timeIntervalSince1970 ?? 0)
        let amount = Decimal.fromSubstrateAmount(
            BigUInt(string: reward.amount) ?? 0,
            precision: Int16(asset.precision)
        ) ?? .zero

        let accountId = try? AddressFactory.accountId(
            from: address,
            chain: chain
        )
        let peerId = accountId?.toHex() ?? address

        return AssetTransactionData(
            transactionId: reward.identifier,
            status: .commited,
            assetId: asset.id,
            peerId: peerId,
            peerFirstName: reward.validator,
            peerLastName: nil,
            peerName: TransactionType.reward.rawValue,
            details: "#\(reward.era ?? 0)",
            amount: AmountDecimal(value: amount),
            fees: [],
            timestamp: timestamp,
            type: TransactionType.reward.rawValue,
            reason: reward.identifier,
            context: nil
        )
    }

    static func createTransaction(
        bond: GiantsquidBond,
        address: String,
        chain: ChainModel,
        asset: AssetModel
    ) -> AssetTransactionData {
        let locale = LocalizationManager.shared.selectedLocale
        let dateFormatter = DateFormatter.giantsquidDate
        let date = dateFormatter.value(for: locale).date(from: bond.timestamp)
        let timestamp = Int64(date?.timeIntervalSince1970 ?? 0)
        let amount = Decimal.fromSubstrateAmount(
            BigUInt(string: bond.amount) ?? 0,
            precision: Int16(asset.precision)
        ) ?? .zero

        let accountId = try? AddressFactory.accountId(
            from: address,
            chain: chain
        )
        let peerId = accountId?.toHex() ?? address

        return AssetTransactionData(
            transactionId: bond.id,
            status: .commited,
            assetId: asset.id,
            peerId: peerId,
            peerFirstName: bond.accountId,
            peerLastName: nil,
            peerName: TransactionType.extrinsic.rawValue,
            details: "#\(bond.blockNumber)",
            amount: AmountDecimal(value: amount),
            fees: [],
            timestamp: timestamp,
            type: TransactionType.extrinsic.rawValue,
            reason: bond.identifier,
            context: nil
        )
    }

    static func createTransaction(
        slash: GiantsquidSlash,
        address: String,
        chain: ChainModel,
        asset: AssetModel
    ) -> AssetTransactionData {
        let locale = LocalizationManager.shared.selectedLocale
        let dateFormatter = DateFormatter.giantsquidDate
        let date = dateFormatter.value(for: locale).date(from: slash.timestamp)
        let timestamp = Int64(date?.timeIntervalSince1970 ?? 0)
        let amount = Decimal.fromSubstrateAmount(
            BigUInt(string: slash.amount) ?? 0,
            precision: Int16(asset.precision)
        ) ?? .zero

        let accountId = try? AddressFactory.accountId(
            from: address,
            chain: chain
        )
        let peerId = accountId?.toHex() ?? address

        return AssetTransactionData(
            transactionId: slash.id,
            status: .commited,
            assetId: asset.id,
            peerId: peerId,
            peerFirstName: slash.accountId,
            peerLastName: nil,
            peerName: TransactionType.extrinsic.rawValue,
            details: "#\(slash.blockNumber)",
            amount: AmountDecimal(value: amount),
            fees: [],
            timestamp: timestamp,
            type: TransactionType.extrinsic.rawValue,
            reason: slash.identifier,
            context: nil
        )
    }
}
