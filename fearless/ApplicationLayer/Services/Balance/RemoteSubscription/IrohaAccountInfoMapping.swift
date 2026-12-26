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
            item.asset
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

    static func validateCanonicalXor(
        network: UniversalWalletRegistry.IrohaNetwork,
        chain: ChainModel,
        aliasResolution: IrohaAssetAliasResolution,
        definition: IrohaAssetDefinitionListItem
    ) throws {
        let assetId = network.nativeXorId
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
                error: "SORA XOR does not match the reviewed IrohaSwift/Torii contract"
            )
        }
    }

    // Validate all pages together before fetching metadata or publishing any balances.
    static func validateHoldings(_ items: [IrohaAccountAssetListItem], address: String) throws {
        var seenAssetScopes = Set<String>()
        for item in items {
            guard item.accountID == address, !address.isEmpty,
                  item.assetID == nil || item.assetID == item.asset,
                  let canonicalScope = item.scope, isCanonicalScope(canonicalScope) else {
                throw ConvenienceError(error: "Invalid Iroha account asset identity")
            }
            let canonicalAsset = try IrohaToriiRoutes.normalizeAssetDefinitionId(item.asset)
            guard seenAssetScopes.insert("\(canonicalAsset)\u{0}\(canonicalScope)").inserted else {
                throw ConvenienceError(error: "Duplicate Iroha account asset scope")
            }
        }
    }

    private static func isCanonicalScope(_ scope: String) -> Bool {
        if scope == "global" { return true }
        let prefix = "dataspace:"
        guard scope.hasPrefix(prefix), scope.utf8.count <= prefix.utf8.count + 20,
              let value = UInt64(scope.dropFirst(prefix.count)) else { return false }
        return scope == prefix + String(value)
    }

    private static let maxBalanceInPlanks = (BigUInt(1) << 511) - 1

    static func irohaAccountInfo(
        for chainAsset: ChainAsset,
        address: String,
        items: [IrohaAccountAssetListItem]
    ) throws -> AccountInfo {
        var total = BigUInt.zero
        for item in items where item.asset == chainAsset.asset.id {
            guard item.accountID == address else {
                throw ConvenienceError(error: "Unexpected Iroha balance account")
            }
            let value = try irohaPlanks(from: item.quantity, precision: chainAsset.asset.precision)
            guard value <= maxBalanceInPlanks - total else {
                throw ConvenienceError(error: "Iroha account balance exceeds Numeric")
            }
            total += value
        }
        return AccountInfo(ethBalance: total)
    }

    static func irohaPlanks(from quantity: String, precision: UInt16) throws -> BigUInt {
        let normalized = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(0|[1-9][0-9]*)(\.[0-9]+)?$"#
        guard quantity == normalized, quantity.utf8.count <= 512,
              normalized.range(of: pattern, options: .regularExpression) != nil else {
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
        guard let amount = BigUInt(integerPart + paddedFraction), amount <= maxBalanceInPlanks else {
            throw ConvenienceError(error: "Iroha balance quantity is invalid")
        }
        return amount
    }
}
