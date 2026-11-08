import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class ParachainBalanceStrategyFixture {
    let operations: ParachainOperationFixture
    let manager = BalanceOperationProbe()
    let local = ParachainBalanceLocalProbe()
    let updating = PoolMainUpdating()
    let logger = RemoteContractLogger()
    let output = ParachainBalanceStrategyOutputProbe()
    let history = ParachainBalanceHistoryProbe()
    let asset: ChainAsset
    let wallet: fearless.MetaAccountModel
    let owner = Data(repeating: 2, count: 32)
    let account = Data(repeating: 1, count: 32)
    var strategy: StakingBalanceParachainStrategy?

    init(hasAccount: Bool = true, hasHistory: Bool = true, staking: Bool = true) throws {
        operations = try ParachainOperationFixture()
        let token = AssetModel(
            id: "0", name: "PARA", symbol: "PARA", precision: 2, icon: nil,
            currencyId: nil, existentialDeposit: nil, color: nil, isUtility: true, isNative: true,
            staking: staking ? .paraChain : nil, purchaseProviders: nil, type: nil,
            ethereumType: nil, priceProvider: nil, coingeckoPriceId: nil
        )
        operations.asset.chain.assets = [token]
        asset = ChainAsset(chain: operations.asset.chain, asset: token)
        wallet = fearless.MetaAccountModel(
            metaId: "parachain-balance-contract", name: "Synthetic", substrateAccountId: hasAccount ? account : nil,
            substrateCryptoType: 0, substratePublicKey: hasAccount ? account : nil,
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: []
        )
        let collator = ParachainStakingCandidateInfo(
            address: "synthetic-collator", owner: owner, amount: .init(value: 500),
            metadata: nil, identity: nil, subqueryData: nil
        )
        strategy = StakingBalanceParachainStrategy(
            collator: collator, chainAsset: asset, wallet: wallet,
            operationFactory: operations.factory, operationManager: manager, output: output,
            parachainStakingLocalSubscriptionFactory: local, logger: logger,
            stakingAccountUpdatingService: updating, subqueryHistoryOperationFactory: hasHistory ? history : nil
        )
    }

    var subject: StakingBalanceParachainStrategy { get throws { try XCTUnwrap(strategy) } }
    var error: NSError { NSError(domain: "parachain balance contract", code: 71) }
    var otherAsset: ChainAsset {
        SendPresenterFixture.chainAsset(chainId: "another-parachain", symbol: "OTHER", precision: 2)
    }
    func state(owners: [Data]? = nil) throws -> ParachainStakingDelegatorState {
        try decode([
            "id": account.base64EncodedString(), "total": "500", "lessTotal": "0", "status": ["Active"],
            "delegations": (owners ?? [owner]).map { ["owner": $0.base64EncodedString(), "amount": "500"] }
        ])
    }
    func request() throws -> ParachainStakingScheduledRequest {
        try decode(["delegator": account.base64EncodedString(), "whenExecutable": "9", "action": ["revoke", "500"]])
    }
    func round() throws -> ParachainStakingRoundInfo {
        try decode(["current": "9", "first": "100", "length": "50"])
    }
    func decode<T: Decodable>(_ value: Any) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }
    func pending<T>(_ type: T.Type) throws -> BaseOperation<T> {
        let matches = manager.batches.flatMap { $0 }.compactMap { $0 as? BaseOperation<T> }
            .filter { $0.completionBlock != nil }
        return try XCTUnwrap(matches.last, "Missing requested operation \(type)")
    }
    func complete<T>(_ type: T.Type, _ result: Result<T, Error>) throws {
        let operation = try pending(type)
        operation.result = result
        let callback = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        callback()
    }
}

final class ParachainBalanceLocalProbe: ParachainStakingLocalSubscriptionFactoryProtocol {
    struct Request { let kind: String; let chain: String; let account: Data }
    let delegator = RelaySubscriptionProvider<DecodedParachainDelegatorState>()
    let scheduled = RelaySubscriptionProvider<DecodedParachainScheduledRequests>()
    var requests: [Request] = []
    var failure: Error?
    func getCandidatePool(for _: ChainModel.Id) throws -> AnyDataProvider<DecodedParachainStakingCandidate> {
        throw NSError(domain: "unexpected candidate request", code: 1)
    }
    func getDelegatorState(chainAsset: ChainAsset, accountId: Data) throws -> AnyDataProvider<DecodedParachainDelegatorState> {
        requests.append(Request(kind: "delegator", chain: chainAsset.chain.chainId, account: accountId))
        if let failure { throw failure }
        return AnyDataProvider(delegator)
    }
    func getDelegationScheduledRequests(chainAsset: ChainAsset, accountId: Data) throws -> AnyDataProvider<DecodedParachainScheduledRequests> {
        requests.append(Request(kind: "scheduled", chain: chainAsset.chain.chainId, account: accountId))
        if let failure { throw failure }
        return AnyDataProvider(scheduled)
    }
}

final class ParachainBalanceHistoryProbe: ParachainHistoryOperationFactory {
    var requests: [(String, String)] = []
    func createUnstakingHistoryOperation(delegatorAddress: String, collatorAddress: String) -> BaseOperation<DelegatorHistoryResponse> {
        requests.append((delegatorAddress, collatorAddress))
        return ClosureOperation { BalanceHistoryStub(items: []) as DelegatorHistoryResponse }
    }
}

final class ParachainBalanceStrategyOutputProbe: StakingBalanceParachainStrategyOutput {
    var setups = 0
    var delegations: [ParachainStakingDelegation?] = []
    var requests: [[ParachainStakingScheduledRequest]?] = []
    var rounds: [ParachainStakingRoundInfo?] = []
    var blocks: [UInt32?] = []
    var histories: [DelegatorHistoryResponse?] = []
    var deliveredOnMain: [Bool] = []
    func didSetup() { setups += 1 }
    func didReceiveDelegation(_ delegation: ParachainStakingDelegation?) {
        delegations.append(delegation); deliveredOnMain.append(Thread.isMainThread)
    }
    func didReceiveScheduledRequests(requests: [ParachainStakingScheduledRequest]?) {
        self.requests.append(requests); deliveredOnMain.append(Thread.isMainThread)
    }
    func didReceiveCurrentRound(round: ParachainStakingRoundInfo?) {
        rounds.append(round); deliveredOnMain.append(Thread.isMainThread)
    }
    func didReceiveCurrentBlock(currentBlock: UInt32?) {
        blocks.append(currentBlock); deliveredOnMain.append(Thread.isMainThread)
    }
    func didReceiveSubqueryData(_ subqueryData: DelegatorHistoryResponse?) {
        histories.append(subqueryData); deliveredOnMain.append(Thread.isMainThread)
    }
}
