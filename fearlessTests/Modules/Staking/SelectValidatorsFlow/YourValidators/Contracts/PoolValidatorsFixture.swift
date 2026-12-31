import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class PoolValidatorsFixture {
    let asset = StakingMainFixture.makeAsset(chainId: "pool-validator-contract")
    let wallet: fearless.MetaAccountModel
    let manager = PoolMainManager()
    let local = RelaySubscriptionFactorySpy()
    let pools = PoolMainOperations()
    let validators = PoolValidatorsOperations()
    let output = PoolValidatorsOutput()
    let failure = NSError(domain: "pool-validators-contract", code: 83)
    let pallet = Data("py/nopls".utf8)
    var strategy: YourValidatorListPoolStrategy!
    init(hasAccount: Bool = true) {
        wallet = RewardDestSetupFixture.wallet(seed: 1, hasAccount: hasAccount)
        strategy = YourValidatorListPoolStrategy(
            stakingPoolOperationFactory: pools, chainAsset: asset, wallet: wallet,
            eraValidatorService: RewardEraService(), operationManager: manager,
            chainRegistry: ChainRegistryProtocolStub(), eraCountdownOperationFactory: PoolMainCountdown(),
            stakingLocalSubscriptionFactory: local, runtimeService: BalanceRuntimeProbe(),
            validatorOperationFactory: validators, output: output
        )
    }

    deinit { for operation in manager.batches.flatMap({ $0 }) {
        operation.completionBlock = nil
    } }

    func flush() {
        let done = XCTestExpectation(description: "pool validator callback delivered")
        DispatchQueue.main.async { done.fulfill() }
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 2), .completed)
    }

    func constant(_ result: Result<Data, Error>? = nil) throws {
        let operation = try XCTUnwrap(manager.batches.flatMap { $0 }.compactMap { $0 as? BaseOperation<Data> }.last)
        manager.finish(operation, result: result ?? .success(pallet)); flush()
    }

    func member(_ id: UInt32 = 17) throws -> StakingPoolMember {
        let object: [String: Any] = ["poolId": String(id), "points": "1000", "lastRecordedRewardCounter": "0", "unbondingEras": []]
        return try JSONDecoder().decode(StakingPoolMember.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func pool(_ id: String = "17") throws -> StakingPool {
        let base = try PoolMainModelFixture().pool("Open")
        return StakingPool(id: id, info: base.info, name: "Pool " + id)
    }

    func memberAccountId() throws -> Data {
        try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest())?.accountId)
    }

    func receiveMember(_ id: UInt32 = 17) throws {
        try strategy.handlePoolMember(result: .success(member(id)), accountId: memberAccountId(), chainId: asset.chain.chainId)
        flush()
    }

    var poolOperations: [BaseOperation<StakingPool?>] {
        pools.operations["pool", default: []].compactMap { $0 as? BaseOperation<StakingPool?> }
    }

    func finishPool(_ index: Int = 0, _ value: StakingPool?) throws {
        try manager.finish(XCTUnwrap(poolOperations.indices.contains(index) ? poolOperations[index] : nil), result: .success(value)); flush()
    }

    func nomination(era: UInt32 = 5) throws -> Nomination {
        let object: [String: Any] = ["targets": [Data(repeating: 2, count: 32).base64EncodedString()], "submittedIn": String(era)]
        return try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func finishNomination(_ index: Int = 0, _ result: Result<Nomination?, Error>) throws {
        try manager.finish(XCTUnwrap(validators.nominations.indices.contains(index) ? validators.nominations[index] : nil), result: result); flush()
    }

    func activeEra(_ index: UInt32) {
        strategy.handleActiveEra(result: .success(ActiveEraInfo(index: index)), chainId: asset.chain.chainId)
    }

    func ready(era: UInt32 = 7, submitted: UInt32 = 5) throws {
        strategy.setup(); try constant(); activeEra(era)
        try receiveMember(); try finishPool(0, pool()); try finishNomination(0, .success(nomination(era: submitted)))
    }

    var expectedStash: Data {
        Data("modl".utf8) + pallet + Data([0, 17, 0, 0, 0]) + Data(repeating: 0, count: 15)
    }

    func executeValidators() throws {
        let batch = try XCTUnwrap(manager.batches.last)
        let completions = DispatchGroup()
        for operation in batch {
            completions.enter()
            let callback = operation.completionBlock
            operation.completionBlock = { callback?(); completions.leave() }
        }
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        queue.addOperations(batch, waitUntilFinished: true)
        XCTAssertEqual(completions.wait(timeout: .now() + 2), .success)
        flush()
    }

    func finishValidators(_ index: Int, _ result: Result<YourValidatorsModel, Error>) throws {
        let wrappers = manager.batches.flatMap { $0 }.compactMap { $0 as? BaseOperation<YourValidatorsModel> }
        try manager.finish(XCTUnwrap(wrappers.indices.contains(index) ? wrappers[index] : nil), result: result); flush()
    }
}

final class PoolValidatorsOperations: ValidatorOperationFactoryProtocolStub, @unchecked Sendable {
    var nominationAccounts: [Data] = []
    var nominations: [BaseOperation<Nomination?>] = []
    var selectedRequests: [(Nomination, String)] = []
    var activeRequests: [String] = []
    var pendingRequests: [[Data]] = []
    var selected: [SelectedValidatorInfo] = [SelectedValidatorInfo(address: "selected")]
    var active: [SelectedValidatorInfo] = [SelectedValidatorInfo(address: "active")]
    var pending: [SelectedValidatorInfo] = [SelectedValidatorInfo(address: "pending")]
    var failure: Error?
    override func nomination(accountId: AccountId) -> CompoundOperationWrapper<Nomination?> {
        nominationAccounts.append(accountId)
        let operation = BaseOperation<Nomination?>(); nominations.append(operation)
        return CompoundOperationWrapper(targetOperation: operation)
    }

    override func allSelectedOperation(by nomination: Nomination, nominatorAddress: AccountAddress) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        selectedRequests.append((nomination, nominatorAddress)); return values(selected)
    }

    override func activeValidatorsOperation(for address: AccountAddress) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        activeRequests.append(address); return values(active)
    }

    override func pendingValidatorsOperation(for ids: [AccountId]) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        pendingRequests.append(ids); return values(pending)
    }

    private func values(_ value: [SelectedValidatorInfo]) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        if let failure {
            return .createWithError(failure)
        }; return .createWithResult(value)
    }
}

final class PoolValidatorsOutput: YourValidatorListPoolStrategyOutput {
    var members: [StakingPoolMember?] = []
    var pools: [StakingPool?] = []
    var errors: [Error] = []
    var constants: [Result<Data, Error>] = []
    var models: [Result<YourValidatorsModel, Error>] = []
    var nominations: [Nomination?] = []
    var callbackThreads: [Bool] = []
    func didReceive(stakeInfo: StakingPoolMember?) {
        members.append(stakeInfo); callbackThreads.append(Thread.isMainThread)
    }

    func didReceive(stakingPool: StakingPool?) {
        pools.append(stakingPool); callbackThreads.append(Thread.isMainThread)
    }

    func didReceive(error: Error) {
        errors.append(error); callbackThreads.append(Thread.isMainThread)
    }

    func didReceive(palletIdResult: Result<Data, Error>) {
        constants.append(palletIdResult); callbackThreads.append(Thread.isMainThread)
    }

    func didReceiveValidators(result: Result<YourValidatorsModel, Error>) {
        models.append(result); callbackThreads.append(Thread.isMainThread)
    }

    func didReceive(nomination: Nomination?) {
        nominations.append(nomination); callbackThreads.append(Thread.isMainThread)
    }
}
