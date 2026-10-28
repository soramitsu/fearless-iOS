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

struct AssetHubPayoutsOperationFactory {
    let chain: ChainModel
    let account: AccountId
    let validatorMode: Bool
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
        let pages = try await discoverPages(scanner: scanner, eras: eras)
        var results: [PayoutInfo] = []
        // Historical pages, including former nominations, are discovered from chain storage.
        // Current Nominations and third-party indexers are not authoritative for claims.
        for page in pages {
            try Task.checkCancellation()
            if let payout = try await calculate(page: page, queries: queries) { results.append(payout) }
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
                if (validatorMode && key.accountId == account) || (!validatorMode && exposure.others.contains(where: { $0.who == account })) {
                    guard pages.count < 10000 else { throw AssetHubPagedStorage.Failure.limitExceeded }
                    pages.append(AssetHubPayoutPage(era: key.era, validator: key.accountId, index: key.page, exposure: exposure))
                }
            }
        }
        if validatorMode {
            try await scanner.forEachPage(path: .erasStakersOverview) { (responses: [StorageResponse<ValidatorExposureMetadata>]) in
                for response in responses {
                    let key: ErasStakersOverviewKey = try scanner.decodeKey(response.key, path: .erasStakersOverview, type: .erasStakersOverviewKey)
                    guard eras.contains(key.era), key.accountId == account, let overview = response.value,
                          overview.pageCount == 0, overview.own > 0 else { continue }
                    pages.append(AssetHubPayoutPage(
                        era: key.era,
                        validator: key.accountId,
                        index: 0,
                        exposure: ValidatorExposurePage(others: [], pageTotal: 0)
                    ))
                }
            }
        }
        return pages
    }

    private func calculate(page: AssetHubPayoutPage, queries: AssetHubStakingQueries) async throws -> PayoutInfo? {
        let claimed: [StringScaleMapper<UInt32>] = try await queries.validator(.claimedRewards, era: page.era, account: page.validator)
        guard !claimed.contains(where: { $0.value == page.index }) else { return nil }
        let overview: ValidatorExposureMetadata = try await queries.validator(.erasStakersOverview, era: page.era, account: page.validator)
        let prefs: ValidatorPrefs = try await queries.validator(.erasPrefs, era: page.era, account: page.validator)
        let reward: StringScaleMapper<BigUInt> = try await queries.era(.totalValidatorReward, era: page.era)
        let points: EraRewardPoints = try await queries.era(.rewardPointsPerValidator, era: page.era)
        let individual = points.individual.first(where: { $0.accountId == page.validator })?.rewardPoint ?? 0
        let incentive = validatorMode ? try await queries.validatorIncentive(era: page.era, account: page.validator, points: individual) : .zero
        let amount = try AssetHubRewardMath.payout(
            allocation: .init(reward: reward.value, points: individual, totalPoints: points.total, commission: prefs.commission, incentive: incentive),
            exposure: .init(overview: overview, page: page.exposure, pageIndex: page.index),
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
