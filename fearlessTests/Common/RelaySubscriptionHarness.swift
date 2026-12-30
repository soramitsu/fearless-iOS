import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class RelaySubscriptionHarness: RelaychainStakingLocalStorageSubscriber,
    RelaychainStakingLocalSubscriptionHandler {
    struct Event {
        let kind: String; let value: Any?; let error: Error?; let account: Data?; let chain: String
    }

    let factory: RelaySubscriptionFactorySpy
    var stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol { factory }
    var events: [Event] = []
    var onEvent: (() -> Void)?
    init(factory: RelaySubscriptionFactorySpy = RelaySubscriptionFactorySpy()) { self.factory = factory }
    private func record<T>(_ result: Result<T?, Error>, kind: String, account: Data?, chain: String) {
        switch result {
        case let .success(value): events
            .append(Event(kind: kind, value: value, error: nil, account: account, chain: chain))
        case let .failure(error): events
            .append(Event(kind: kind, value: nil, error: error, account: account, chain: chain))
        }
        onEvent?()
    }

    func handleMinNominatorBond(result: Result<BigUInt?, Error>, chainId: ChainModel.Id) {
        record(result, kind: "MinimumBond", account: nil, chain: chainId)
    }

    func handleCounterForNominators(result: Result<UInt32?, Error>, chainId: ChainModel.Id) {
        record(result, kind: "NominatorCount", account: nil, chain: chainId)
    }

    func handleMaxNominatorsCount(result: Result<UInt32?, Error>, chainId: ChainModel.Id) {
        record(result, kind: "MaximumNominators", account: nil, chain: chainId)
    }

    func handleNomination(result: Result<Nomination?, Error>, accountId: AccountId, chainId: ChainModel.Id) {
        record(result, kind: "Nomination", account: accountId, chain: chainId)
    }

    func handleValidator(
        result: Result<ValidatorPrefs?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        record(result, kind: "Validator", account: accountId, chain: chainId)
    }

    func handleLedgerInfo(
        result: Result<StakingLedger?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        record(result, kind: "Ledger", account: accountId, chain: chainId)
    }

    func handleActiveEra(result: Result<ActiveEraInfo?, Error>, chainId: ChainModel.Id) {
        record(result, kind: "ActiveEra", account: nil, chain: chainId)
    }

    func handleCurrentEra(result: Result<EraIndex?, Error>, chainId: ChainModel.Id) {
        record(result, kind: "CurrentEra", account: nil, chain: chainId)
    }

    func handlePayee(
        result: Result<RewardDestinationArg?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        record(result, kind: "Payee", account: accountId, chain: chainId)
    }

    func handlePoolMember(
        result: Result<StakingPoolMember?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        record(result, kind: "PoolMember", account: accountId, chain: chainId)
    }

    static let account = Data(repeating: 7, count: 32)
    static let asset = SendPresenterFixture.chainAsset(
        chainId: "relay-subscription",
        symbol: "STAKE",
        precision: 12
    )
    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }
}
