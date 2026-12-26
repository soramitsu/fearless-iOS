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

        let rawFees = [transfer.feeAmount.flatMap { BigUInt(string: $0) }, transfer.signedData?.fee?.partialFee]
        let fees: [AssetTransactionFee] = rawFees.compactMap { rawFee in
            guard let rawFee, let amount = Decimal.fromSubstrateAmount(rawFee, precision: Int16(asset.precision)) else {
                return nil
            }
            return AssetTransactionFee(identifier: asset.id, assetId: asset.id, amount: AmountDecimal(value: amount), context: nil)
        }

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
            fees: fees,
            timestamp: timestamp,
            type: type.rawValue,
            reason: nil,
            context: [:]
        )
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
