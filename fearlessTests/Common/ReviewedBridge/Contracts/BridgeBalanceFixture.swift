import BigInt
import SSFModels
@testable import fearless

final class BridgeBalanceRemote: AccountInfoRemoteService {
    var values: [ChainAssetId: AccountInfo?] = [:]
    var failure: Error?
    private(set) var chainIds: [String] = []
    private(set) var walletIds: [String] = []

    func fetchAccountInfos(for chain: ChainModel, wallet: MetaAccountModel) async throws
        -> [ChainAssetId: AccountInfo?] {
        chainIds.append(chain.chainId)
        walletIds.append(wallet.metaId)
        if let failure = failure { throw failure }
        return values
    }

    func fetchAccountInfo(for _: ChainAsset, wallet _: MetaAccountModel) async throws -> AccountInfo? {
        throw BridgeContractFailure.balance
    }
}

struct BridgeBalanceFixture {
    let definition: ReviewedXcmRouteDefinition
    let origin: AssetModel
    let fee: AssetModel
    let remote = BridgeBalanceRemote()

    init() throws {
        definition = try BridgeContractModels.definition()
        origin = BridgeContractModels.token(definition)
        fee = BridgeContractModels.fee()
    }

    func chain(_ assets: [AssetModel]? = nil) -> ChainModel {
        BridgeContractModels.chain(definition, assets: assets ?? [origin, fee])
    }

    func provider(
        assets: [AssetModel]? = nil, wallet: MetaAccountModel = BridgeContractModels.wallet()
    ) -> ReviewedCrossChainBalanceProvider {
        ReviewedCrossChainBalanceProvider(
            wallet: wallet, chain: chain(assets), definition: definition, accountInfoRemoteService: remote
        )
    }

    func put(_ asset: AssetModel, free: BigUInt, frozen: BigUInt = 0, reserved: BigUInt = 0) {
        let account = AccountInfo(
            nonce: 0, consumers: 0, providers: 0,
            data: AccountData(free: free, reserved: reserved, frozen: frozen)
        )
        remote.values[ChainAsset(chain: chain(), asset: asset).chainAssetId] = account
    }
}
