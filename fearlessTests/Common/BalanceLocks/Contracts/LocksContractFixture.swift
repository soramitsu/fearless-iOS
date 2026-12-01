import BigInt
import Foundation
import SSFModels
import XCTest
@testable import fearless

actor LocksCrowdloanProbe: CrowdloanService {
    var result: Result<CrowdloanContributionDict, Error> = .success([:])
    private(set) var accounts: [Data] = []

    func set(_ value: Result<CrowdloanContributionDict, Error>) { result = value }

    func fetchContributions(accountId: Data) async throws -> CrowdloanContributionDict {
        accounts.append(accountId)
        return try result.get()
    }
}

final class LocksContractFixture {
    static let account = Data(repeating: 0x51, count: 32)
    static let currency = CurrencyId.assets(id: "77")
    let storage = LocksStorageProbe()
    let crowdloan = LocksCrowdloanProbe()
    let pools = PoolMainOperations()
    let asset: ChainAsset
    let service: BalanceLocksFetchingDefault

    init(staking: Bool = true, utility: Bool = true, precision: UInt16 = 2) {
        let model = AssetModel(
            id: utility ? "native" : "77", name: "Synthetic locks asset", symbol: "LOCK",
            precision: precision, currencyId: utility ? nil : "77",
            isUtility: utility, isNative: utility, type: utility ? nil : .assets
        )
        let chain = ChainModel(
            rank: nil, disabled: false,
            chainId: staking ? PolkamarktConstants.soraChainId : "synthetic-locks-chain",
            paraId: nil, name: staking ? "Sora Mainnet" : "Synthetic locks chain", assets: [model], xcm: nil,
            nodes: [], addressPrefix: 42, icon: nil, iosMinAppVersion: nil, identityChain: nil
        )
        asset = ChainAsset(chain: chain, asset: model)
        pools.pending = nil
        service = BalanceLocksFetchingDefault(
            storageRequestPerformer: storage, chainAsset: asset,
            crowdloanService: crowdloan, stakingPoolOperationFactory: pools
        )
        XCTAssertEqual(chain.hasStakingRewardHistory || chain.isSora, staking)
        XCTAssertEqual(asset.isUtility, utility)
        if !utility { XCTAssertEqual(asset.currencyId, Self.currency) }
    }

    func ledger(active: String = "12345", unlocking: [[String: String]] = []) async throws {
        let activeAmount = try XCTUnwrap(BigUInt(active))
        let unlockingAmount = try unlocking.reduce(BigUInt.zero) { total, item in
            try total + XCTUnwrap(BigUInt(XCTUnwrap(item["value"])))
        }
        try await storage.set("Staking.Ledger", json: [
            "stash": Self.account.base64EncodedString(), "total": String(activeAmount + unlockingAmount),
            "active": active,
            "unlocking": unlocking, "claimedRewards": []
        ])
    }

    func member(points: String = "12345", unlocking: [[String: String]] = []) async throws {
        try await storage.set("NominationPools.PoolMembers", json: [
            "poolId": "7", "points": points, "lastRecordedRewardCounter": "0", "unbondingEras": unlocking
        ])
    }

    func era(_ value: String = "10") async throws { try await storage.set("Staking.CurrentEra", json: value) }

    static func lock(_ id: String, amount: String, token: Bool = false) -> [String: Any] {
        var value: [String: Any] = ["id": id.utf8.map { String($0) }, "amount": amount]
        if !token { value["reasons"] = ["All"] }
        return value
    }

    func accountInfo(status: String, amount: String = "12345") async throws {
        try await storage.set("Assets.Account", json: ["balance": amount, "status": [status]])
    }

    func assertRequestAccount(_ variant: AccountIdVariant, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .accountId(value) = variant else {
            return XCTFail("Expected the supplied raw account identifier", file: file, line: line)
        }
        XCTAssertEqual(value, Self.account, file: file, line: line)
    }

    func close() {
        // The service has resumed its public await before tests release the fixture.
        // Remove the production operation's self-capturing completion after it finished.
        for operation in pools.operations.values.flatMap({ $0 }) {
            operation.waitUntilFinished()
            operation.completionBlock = nil
        }
    }
}

@MainActor
class LocksContractTestCase: XCTestCase {
    private var fixtures: [LocksContractFixture] = []

    func fixture(staking: Bool = true, utility: Bool = true, precision: UInt16 = 2) -> LocksContractFixture {
        let result = LocksContractFixture(staking: staking, utility: utility, precision: precision)
        fixtures.append(result)
        return result
    }

    override func tearDown() {
        fixtures.forEach { $0.close() }
        fixtures.removeAll()
        super.tearDown()
    }

    func expectStorageFailure(_ body: () async throws -> Void) async {
        do { try await body()
            XCTFail("A failed read must not masquerade as an authoritative balance")
        } catch { XCTAssertEqual(error as? LocksProbeError, .storage) }
    }

    func assertLocks(
        _ locks: StakingLocks, staked: Decimal, unstaking: Decimal = 0,
        redeemable: Decimal = 0, claimable: Decimal? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(locks.staked, staked, file: file, line: line)
        XCTAssertEqual(locks.unstaking, unstaking, file: file, line: line)
        XCTAssertEqual(locks.redeemable, redeemable, file: file, line: line)
        XCTAssertEqual(locks.claimable, claimable, file: file, line: line)
    }
}
