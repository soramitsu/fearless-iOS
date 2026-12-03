import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelaySubscriptionFactorySpy: RelaychainStakingLocalSubscriptionFactoryProtocol {
    struct Request { let kind: String; let account: Data?; let chain: String }
    var error: Error?
    var requests: [Request] = []
    let minimumBond = RelaySubscriptionProvider<DecodedBigUInt>()
    func getMinNominatorBondProvider(for chainId: ChainModel.Id) throws -> AnyDataProvider<DecodedBigUInt> {
        requests.append(Request(kind: "MinimumBond", account: nil, chain: chainId))
        if let error = error { throw error }
        return AnyDataProvider(minimumBond)
    }

    let nominatorCount = RelaySubscriptionProvider<DecodedU32>()
    func getCounterForNominatorsProvider(for chainId: ChainModel.Id) throws -> AnyDataProvider<DecodedU32> {
        requests.append(Request(kind: "NominatorCount", account: nil, chain: chainId))
        if let error = error { throw error }
        return AnyDataProvider(nominatorCount)
    }

    let maximumNominators = RelaySubscriptionProvider<DecodedU32>()
    func getMaxNominatorsCountProvider(for chainId: ChainModel.Id) throws -> AnyDataProvider<DecodedU32> {
        requests.append(Request(kind: "MaximumNominators", account: nil, chain: chainId))
        if let error = error { throw error }
        return AnyDataProvider(maximumNominators)
    }

    let nomination = RelaySubscriptionProvider<DecodedNomination>()
    func getNominationProvider(
        for accountId: AccountId,
        chainAsset: ChainAsset
    ) throws -> AnyDataProvider<DecodedNomination> {
        requests.append(Request(kind: "Nomination", account: accountId, chain: chainAsset.chain.chainId))
        if let error = error { throw error }
        return AnyDataProvider(nomination)
    }

    let validator = RelaySubscriptionProvider<DecodedValidator>()
    func getValidatorProvider(
        for accountId: AccountId,
        chainAsset: ChainAsset
    ) throws -> AnyDataProvider<DecodedValidator> {
        requests.append(Request(kind: "Validator", account: accountId, chain: chainAsset.chain.chainId))
        if let error = error { throw error }
        return AnyDataProvider(validator)
    }

    let ledger = RelaySubscriptionProvider<DecodedLedgerInfo>()
    func getLedgerInfoProvider(
        for accountId: AccountId,
        chainAsset: ChainAsset
    ) throws -> AnyDataProvider<DecodedLedgerInfo> {
        requests.append(Request(kind: "Ledger", account: accountId, chain: chainAsset.chain.chainId))
        if let error = error { throw error }
        return AnyDataProvider(ledger)
    }

    let activeEra = RelaySubscriptionProvider<DecodedActiveEra>()
    func getActiveEra(for chainId: ChainModel.Id) throws -> AnyDataProvider<DecodedActiveEra> {
        requests.append(Request(kind: "ActiveEra", account: nil, chain: chainId))
        if let error = error { throw error }
        return AnyDataProvider(activeEra)
    }

    let currentEra = RelaySubscriptionProvider<DecodedEraIndex>()
    func getCurrentEra(for chainId: ChainModel.Id) throws -> AnyDataProvider<DecodedEraIndex> {
        requests.append(Request(kind: "CurrentEra", account: nil, chain: chainId))
        if let error = error { throw error }
        return AnyDataProvider(currentEra)
    }

    let payee = RelaySubscriptionProvider<DecodedPayee>()
    func getPayee(for accountId: AccountId, chainAsset: ChainAsset) throws -> AnyDataProvider<DecodedPayee> {
        requests.append(Request(kind: "Payee", account: accountId, chain: chainAsset.chain.chainId))
        if let error = error { throw error }
        return AnyDataProvider(payee)
    }

    let poolMember = RelaySubscriptionProvider<DecodedPoolMember>()
    func getPoolMembersProvider(
        for chainAsset: ChainAsset,
        accountId: AccountId
    ) throws -> AnyDataProvider<DecodedPoolMember> {
        requests.append(Request(kind: "PoolMember", account: accountId, chain: chainAsset.chain.chainId))
        if let error = error { throw error }
        return AnyDataProvider(poolMember)
    }

    func getTotalReward(
        for _: AccountAddress,
        chain _: ChainModel,
        assetPrecision _: Int16
    ) throws -> AnySingleValueProvider<TotalRewardItem> {
        throw NSError(domain: "unexpected total reward", code: 1)
    }

    func getStashItemProvider(for address: AccountAddress, chainId: String) -> StreamableProvider<StashItem> {
        SubstrateDataProviderFactory(
            facade: SubstrateStorageTestFacade(),
            operationManager: OperationManager()
        )
        .createStashItemProvider(for: address, chainId: chainId)
    }
}
