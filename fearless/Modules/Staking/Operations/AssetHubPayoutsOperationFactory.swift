import Foundation
import RobinHood
import SSFModels
import SSFUtils
import SSFRuntimeCodingService
import BigInt

struct AssetHubPayoutPage {
    let era: EraIndex
    let validator: AccountId
    let index: UInt32
    let exposure: ValidatorExposurePage
}

private struct AssetHubPayoutEra {
    let reward: BigUInt
    let points: EraRewardPoints
}

private struct AssetHubPayoutValidator {
    let claimed: [StringScaleMapper<UInt32>]
    let overview: ValidatorExposureMetadata
    let prefs: ValidatorPrefs
    let incentive: BigUInt
}

struct AssetHubPayoutsOperationFactory {
    let chain: ChainModel
    let account: AccountId
    let runtime: RuntimeCodingServiceProtocol
    let engine: JSONRPCEngine
    var storage: AsyncStorageRequestFactory = AsyncStorageRequestDefault()

    func create() -> CompoundOperationWrapper<PayoutsInfo> {
        CompoundOperationWrapper(targetOperation: AwaitOperation { try await fetch() })
    }

    private func fetch() async throws -> PayoutsInfo {
        let coder = try await runtime.fetchCoderFactory()
        let hash: String = try await JSONRPCListWorker(engine: engine, method: RPCMethod.getFinalizedBlockHash, parameters: []).performCall()
        let scanner = AssetHubPagedStorage(engine: engine, runtime: coder, block: try Data(hexStringSSF: hash), storage: storage)
        let queries = AssetHubStakingQueries(scanner: scanner)
        let active: ActiveEraInfo = try await queries.plain(.activeEra)
        let current: StringScaleMapper<EraIndex> = try await queries.plain(.currentEra)
        let constant = PrimitiveConstantOperation<UInt32>(path: .historyDepth)
        constant.codingFactory = coder
        constant.start()
        let depth = try constant.extractNoCancellableResultData()
        let history = ChainHistoryRange(currentEra: current.value, activeEra: active.index, historyDepth: depth)
        let eras = Set(history.eraList)
        let deadline = Date().addingTimeInterval(scanner.maximumDuration)
        let pages = try await discoverPages(scanner: scanner, eras: eras)
        var eraCache: [EraIndex: AssetHubPayoutEra] = [:]
        var validatorCache: [String: AssetHubPayoutValidator] = [:]
        var claimCache: [String: [StringScaleMapper<UInt32>]] = [:]
        var results: [PayoutInfo] = []
        // Historical pages, including former nominations, are discovered from chain storage.
        // Current Nominations and third-party indexers are not authoritative for claims.
        for page in pages {
            try Task.checkCancellation()
            guard Date() < deadline else { throw AssetHubPagedStorage.Failure.limitExceeded }
            let key = "\(page.era):\(page.validator.toHex())"
            let claimed: [StringScaleMapper<UInt32>]
            if let cached = claimCache[key] { claimed = cached }
            else { claimed = try await queries.validator(.claimedRewards, era: page.era, account: page.validator) }
            claimCache[key] = claimed
            if claimed.contains(where: { $0.value == page.index }) { continue }
            let era: AssetHubPayoutEra
            if let cached = eraCache[page.era] { era = cached }
            else { era = try await eraEvidence(era: page.era, queries: queries) }
            eraCache[page.era] = era
            let validator: AssetHubPayoutValidator
            if let cached = validatorCache[key] { validator = cached }
            else { validator = try await validatorEvidence(page: page, queries: queries, era: era, claimed: claimed) }
            validatorCache[key] = validator
            if let payout = try calculate(page: page, era: era, validator: validator) { results.append(payout) }
        }
        return PayoutsInfo(activeEra: active.index, historyDepth: depth, payouts: results.sorted {
            if $0.era != $1.era { return $0.era > $1.era }
            if $0.validator != $1.validator { return $0.validator.lexicographicallyPrecedes($1.validator) }
            return ($0.page ?? 0) < ($1.page ?? 0)
        })
    }

    private func discoverPages(scanner: AssetHubPagedStorage, eras: Set<EraIndex>) async throws -> [AssetHubPayoutPage] {
        var pages: [AssetHubPayoutPage] = []
        try await scanner.forEachPage(path: .erasStakersPaged) { (responses: [StorageResponse<ValidatorExposurePage>]) in
            for response in responses {
                let key: ErasStakersPagedKey = try scanner.decodeKey(response.key, path: .erasStakersPaged, type: .erasStakersPagedKey)
                guard eras.contains(key.era) else { continue }
                guard let exposure = response.value else { throw AssetHubPagedStorage.Failure.invalidPage }
                if key.accountId == account || exposure.others.contains(where: { $0.who == account }) {
                    guard pages.count < 10000 else { throw AssetHubPagedStorage.Failure.limitExceeded }
                    pages.append(AssetHubPayoutPage(era: key.era, validator: key.accountId, index: key.page, exposure: exposure))
                }
            }
        }
        // A current nominator or chilled account may still own unpaid validator rewards.
        // Query only this account's overview in each retained era, including virtual page zero.
        let orderedEras = eras.sorted()
        if !orderedEras.isEmpty {
            let parameters = orderedEras.map { era in
                [[NMapKeyParam(value: StringScaleMapper(value: era)) as NMapKeyParamProtocol], [NMapKeyParam(value: account) as NMapKeyParamProtocol]]
            }
            let overviews: [StorageResponse<ValidatorExposureMetadata>] = try await storage.queryItems(
                engine: engine, keyParams: parameters, factory: scanner.runtime, storagePath: .erasStakersOverview, at: scanner.block
            )
            guard overviews.count == orderedEras.count else { throw AssetHubPagedStorage.Failure.invalidPage }
            for (era, response) in zip(orderedEras, overviews) {
                guard let overview = response.value, overview.pageCount == 0, overview.own > 0 else { continue }
                guard pages.count < 10000 else { throw AssetHubPagedStorage.Failure.limitExceeded }
                pages.append(AssetHubPayoutPage(era: era, validator: account, index: 0, exposure: ValidatorExposurePage(others: [], pageTotal: 0)))
            }
        }
        return pages
    }

    private func eraEvidence(era: EraIndex, queries: AssetHubStakingQueries) async throws -> AssetHubPayoutEra {
        let reward: StringScaleMapper<BigUInt> = try await queries.era(.totalValidatorReward, era: era)
        let points: EraRewardPoints = try await queries.era(.rewardPointsPerValidator, era: era)
        guard Set(points.individual.map(\.accountId)).count == points.individual.count,
              points.individual.reduce(UInt64(0), { $0 + UInt64($1.rewardPoint) }) == UInt64(points.total) else {
            throw EraValidatorServiceError.unexpectedInfo
        }
        return AssetHubPayoutEra(reward: reward.value, points: points)
    }

    private func validatorEvidence(page: AssetHubPayoutPage, queries: AssetHubStakingQueries, era: AssetHubPayoutEra, claimed: [StringScaleMapper<UInt32>]) async throws -> AssetHubPayoutValidator {
        let overview: ValidatorExposureMetadata = try await queries.validator(.erasStakersOverview, era: page.era, account: page.validator)
        let prefs: ValidatorPrefs = try await queries.validator(.erasPrefs, era: page.era, account: page.validator)
        let points = era.points.individual.first(where: { $0.accountId == page.validator })?.rewardPoint ?? 0
        let incentive = page.validator == account ? try await queries.validatorIncentive(era: page.era, account: page.validator, points: points) : .zero
        return AssetHubPayoutValidator(claimed: claimed, overview: overview, prefs: prefs, incentive: incentive)
    }

    private func calculate(page: AssetHubPayoutPage, era: AssetHubPayoutEra, validator: AssetHubPayoutValidator) throws -> PayoutInfo? {
        guard !validator.claimed.contains(where: { $0.value == page.index }) else { return nil }
        let individual = era.points.individual.first(where: { $0.accountId == page.validator })?.rewardPoint ?? 0
        let amount = try AssetHubRewardMath.payout(
            allocation: .init(reward: era.reward, points: individual, totalPoints: era.points.total, commission: validator.prefs.commission, incentive: validator.incentive),
            exposure: .init(overview: validator.overview, page: page.exposure, pageIndex: page.index),
            account: account, validator: page.validator
        )
        guard amount > 0 else { return nil }
        guard let asset = chain.assets.first(where: { $0.id == AssetHubStakingRoute.staking(on: chain.chainId)?.nativeAssetId }),
              let decimal = Decimal.fromSubstrateAmount(amount, precision: Int16(asset.precision)) else {
            throw EraValidatorServiceError.unexpectedInfo
        }
        return PayoutInfo(era: page.era, validator: page.validator, reward: decimal, identity: nil, page: page.index)
    }
}
