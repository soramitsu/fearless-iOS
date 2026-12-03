import Foundation
import SSFStorageQueryKit
import SSFChainRegistry
import SSFNetwork
import SSFModels
import SSFUtils
import RobinHood
import BigInt
import IrohaCrypto
import SoraKeystore

enum IrohaAccountInfoMapping {
    static func sanitizedAssetText(_ value: String?) -> String? {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalized.isEmpty,
              normalized.count <= 80,
              normalized.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }

        return normalized
    }

    static func shortenedAssetIdentifier(_ value: String) -> String {
        guard value.count > 12 else {
            return value
        }

        return "\(value.prefix(5))…\(value.suffix(5))"
    }

    static func discoveredIrohaAssets(
        from items: [IrohaAccountAssetListItem],
        definitions: [IrohaAssetDefinitionListItem],
        chain: ChainModel
    ) throws -> [(asset: AssetModel, isMetadataMissing: Bool)] {
        let registryIds = Set(chain.assets.map(\.id))
        let groupedItems = Dictionary(grouping: items) { item in
            sanitizedAssetText(item.assetID) ?? item.asset
        }

        return try groupedItems.compactMap { assetId, heldItems in
            guard !assetId.isEmpty, !registryIds.contains(assetId) else {
                return nil
            }

            let definition = definitions.first { $0.id == assetId }
            let precisionResult = irohaPrecision(
                assetId: assetId,
                definition: definition,
                quantities: heldItems.map(\.quantity),
                chain: chain
            )
            let amounts = try heldItems.map {
                try irohaPlanks(from: $0.quantity, precision: precisionResult.precision)
            }
            guard amounts.contains(where: { !$0.isZero }) else {
                return nil
            }
            let alias = sanitizedAssetText(definition?.alias) ??
                heldItems.compactMap { sanitizedAssetText($0.assetAlias) }.first
            let name = sanitizedAssetText(definition?.name) ??
                heldItems.compactMap { sanitizedAssetText($0.assetName) }.first ??
                alias ?? shortenedAssetIdentifier(assetId)
            let symbol = alias ?? name
            let asset = AssetModel(
                id: assetId,
                name: name,
                symbol: symbol,
                precision: precisionResult.precision,
                icon: nil,
                price: nil,
                fiatDayChange: nil,
                currencyId: assetId,
                existentialDeposit: nil,
                color: nil,
                isUtility: false,
                isNative: false,
                staking: nil,
                purchaseProviders: nil,
                type: nil,
                ethereumType: nil,
                priceProvider: nil,
                coingeckoPriceId: nil
            )
            return (asset, precisionResult.isMetadataMissing)
        }
    }

    private static func irohaPrecision(
        assetId: String,
        definition: IrohaAssetDefinitionListItem?,
        quantities: [String],
        chain: ChainModel
    ) -> (precision: UInt16, isMetadataMissing: Bool) {
        let key = AssetKey(ecosystem: "iroha", chainId: chain.chainId, assetId: assetId)
        if let spec = definition?.spec {
            if let precision = spec.fixedPointAdapterPrecision {
                return (precision, false)
            }

            return (UInt16(IrohaAssetDefinitionSpec.maximumScale), true)
        }

        let metadataPrecision = definition?.metadata.flatMap { metadata in
            ["precision", "decimals", "scale"].compactMap { key in
                metadata[key].flatMap(irohaIntegerValue)
            }.first
        }
        if let metadataPrecision,
           metadataPrecision >= 0,
           let precision = UInt16(exactly: metadataPrecision) {
            return (precision, false)
        }
        if let catalogPrecision = chain.assets.first(where: { $0.id == assetId })?.precision {
            return (catalogPrecision, false)
        }
        if let storedPrecision = DynamicAssetPrecisionStore.precision(for: key) {
            return (storedPrecision, true)
        }

        let fractionalDigits = quantities.map { quantity in
            quantity.split(separator: ".", omittingEmptySubsequences: false)[safe: 1]?.count ?? 0
        }.max() ?? 0
        // Iroha account balances are decimal strings. When the definition does
        // not declare a scale, keep an exact fixed-point representation at a
        // conservative scale and mark metadata missing instead of claiming the
        // currently observed fractional length is authoritative.
        let fallbackPrecision = UInt16(clamping: max(18, fractionalDigits))
        return (fallbackPrecision, true)
    }

    private static func irohaIntegerValue(_ value: IrohaJSONValue) -> Int? {
        switch value {
        case let .int(value):
            return Int(exactly: value)
        case let .double(value):
            return value.rounded() == value ? Int(exactly: value) : nil
        case let .string(value):
            return Int(value)
        case .bool, .object, .array, .null:
            return nil
        }
    }

    static func irohaBalanceBaseURL(
        for chain: ChainModel,
        network: UniversalWalletRegistry.IrohaNetwork
    ) -> String? {
        if network == UniversalWalletRegistry.taira {
            return network.toriiBaseURL?.absoluteString
        }

        return chain.externalApi?.history?.url.absoluteString ?? network.toriiBaseURL?.absoluteString
    }

    static func shouldValidateCanonicalTairaXor(
        network: UniversalWalletRegistry.IrohaNetwork
    ) -> Bool {
        network == UniversalWalletRegistry.taira
    }

    static func validateCanonicalTairaXor(
        chain: ChainModel,
        aliasResolution: IrohaAssetAliasResolution,
        definition: IrohaAssetDefinitionListItem
    ) throws {
        let assetId = UniversalWalletRegistry.tairaNativeXorAssetDefinitionId
        let alias = UniversalWalletRegistry.tairaNativeXorAlias
        guard aliasResolution.alias == alias,
              aliasResolution.assetDefinitionID == assetId,
              aliasResolution.assetName.lowercased() == "xor",
              aliasResolution.aliasBinding?.alias == alias,
              aliasResolution.aliasBinding?.status == "permanent",
              definition.id == assetId,
              definition.alias == alias,
              definition.name?.lowercased() == "xor",
              definition.spec != nil,
              definition.spec?.scale == Int(UniversalWalletRegistry.tairaNativeXorPrecision),
              let chainAsset = chain.assets.first(where: { $0.id == assetId }),
              chainAsset.currencyId == alias,
              chainAsset.precision == UniversalWalletRegistry.tairaNativeXorPrecision,
              chainAsset.isUtility,
              chainAsset.isNative else {
            throw ConvenienceError(
                error: "Taira XOR does not match the reviewed IrohaSwift/Torii contract"
            )
        }
    }

    static func irohaAccountInfo(
        for chainAsset: ChainAsset,
        address: String,
        items: [IrohaAccountAssetListItem]
    ) throws -> AccountInfo {
        let amounts = try items
            .filter { irohaAccountAsset($0, matchesAddress: address) && irohaAccountAsset($0, matchesAsset: chainAsset.asset) }
            .map { try irohaPlanks(from: $0.quantity, precision: chainAsset.asset.precision) }

        guard !amounts.isEmpty else {
            return AccountInfo(ethBalance: .zero)
        }

        let amount = amounts.reduce(BigUInt.zero, +)
        return AccountInfo(ethBalance: amount)
    }

    static func irohaAccountAsset(
        _ item: IrohaAccountAssetListItem,
        matchesAddress address: String
    ) -> Bool {
        guard let accountId = item.accountID, !accountId.isEmpty else {
            return true
        }

        return accountId == address
    }

    static func irohaAccountAsset(
        _ item: IrohaAccountAssetListItem,
        matchesAsset asset: AssetModel
    ) -> Bool {
        let chainAssetIds = [
            asset.id,
            asset.currencyId
        ].compactMap { $0 }

        let itemAssetIds = [
            item.asset,
            item.assetID,
            item.assetName,
            item.assetAlias
        ].compactMap { $0 }

        return itemAssetIds.contains { itemId in
            chainAssetIds.contains(itemId)
        }
    }

    private static func irohaPlanks(from quantity: String, precision: UInt16) throws -> BigUInt {
        let normalized = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(0|[1-9][0-9]*)(\.[0-9]+)?$"#
        guard normalized.range(of: pattern, options: .regularExpression) != nil else {
            throw ConvenienceError(error: "Iroha balance quantity is invalid")
        }

        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else {
            throw ConvenienceError(error: "Iroha balance quantity is invalid")
        }

        let integerPart = String(parts[0])
        var fractionPart = parts.count == 2 ? String(parts[1]) : ""
        // Insignificant trailing zeroes do not require additional asset precision.
        while fractionPart.last == "0" {
            fractionPart.removeLast()
        }
        guard fractionPart.count <= Int(precision) else {
            throw ConvenienceError(error: "Iroha balance quantity exceeds its asset precision")
        }

        let paddedFraction = fractionPart.padding(
            toLength: Int(precision),
            withPad: "0",
            startingAt: 0
        )
        guard let amount = BigUInt(integerPart + paddedFraction) else {
            throw ConvenienceError(error: "Iroha balance quantity is invalid")
        }
        return amount
    }
}
