import BigInt
import Foundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class UnbondStateFixture {
    enum Mode: CaseIterable { case relay, pool, parachain }
    let validation = StakingValidatorFixture()
    let output = UnbondStateOutput()
    let calls = UnbondCallProbe()
    let asset = SendPresenterFixture.chainAsset(chainId: "unbond-state", symbol: "TST", precision: 2)
    let wallet = AccountGenerator.generateMetaAccount()
    let error = NSError(domain: "unbond-state-io", code: 71)

    func decode<T: Decodable>(_ type: T.Type, _ json: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: json))
    }

    func accountId() throws -> Data {
        try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest())?.accountId)
    }

    func ledger(_ active: Int) throws -> StakingLedger {
        try decode(StakingLedger.self, [
            "stash": accountId().base64EncodedString(), "total": String(active + 500),
            "active": String(active), "unlocking": [["value": "500", "era": "7"]]
        ])
    }

    func member(_ points: Int = 10000) throws -> StakingPoolMember {
        try decode(StakingPoolMember.self, [
            "poolId": "17", "points": String(points), "lastRecordedRewardCounter": "0",
            "unbondingEras": [["value": "500", "era": "7"]]
        ])
    }

    func poolInfo(root: Bool) throws -> StakingPool {
        let depositor = root ? try accountId() : Data(repeating: 9, count: 32)
        let info = try decode(StakingPoolInfo.self, [
            "points": "10000", "state": ["Open"], "memberCounter": "2",
            "roles": ["depositor": depositor.base64EncodedString()]
        ])
        return StakingPool(id: "17", info: info, name: "Fixture")
    }

    func network(_ minimum: BigUInt?) -> StakingPoolNetworkInfo {
        StakingPoolNetworkInfo(
            minJoinBond: 100, minCreateBond: minimum, existingPoolsCount: 1,
            possiblePoolsCount: 20, maxMembersInPool: 50, maxPoolsMembers: 100
        )
    }

    func nomination() throws -> Nomination {
        try decode(Nomination.self, [
            "targets": [Data(repeating: 3, count: 32).base64EncodedString()], "submittedIn": "4"
        ])
    }

    func account(free: BigUInt = 10000, frozen: BigUInt = 0) -> AccountInfo {
        AccountInfo(
            nonce: 0,
            consumers: 0,
            providers: 1,
            data: AccountData(free: free, reserved: 9999, frozen: frozen)
        )
    }

    func relay() throws -> StakingUnbondSetupRelaychainViewModelState {
        let state = StakingUnbondSetupRelaychainViewModelState(
            chainAsset: asset, wallet: wallet, dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        state.didReceiveStakingLedger(result: .success(try ledger(10000)))
        state.didReceiveController(result: .success(validation.account()))
        state.didReceiveStashItem(result: .success(StashItem(stash: "stash", controller: "controller")))
        state.didReceiveExistentialDeposit(result: .success(200))
        state.didReceiveMinBonded(result: .success(1000))
        output.events = []
        return state
    }

    func pool(root: Bool = false, minimum: BigUInt? = 500) throws -> StakingUnbondSetupPoolViewModelState {
        let state = StakingUnbondSetupPoolViewModelState(
            chainAsset: asset, wallet: wallet, dataValidatingFactory: validation.factory, callFactory: calls
        )
        state.setStateListener(output)
        state.didReceive(stakeInfo: try member())
        state.didReceive(stakingPool: try poolInfo(root: root))
        state.didReceive(networkInfo: network(minimum))
        output.events = []
        return state
    }

    func parachain(collator: Bool = false) throws -> StakingUnbondSetupParachainViewModelState {
        let owner = collator ? try accountId() : Data(repeating: 7, count: 32)
        let candidate = try ParachainStakingCandidateInfo(
            address: "selected-collator", owner: owner, amount: AmountDecimal(value: 100),
            metadata: nil, identity: nil, subqueryData: nil
        )
        let state = StakingUnbondSetupParachainViewModelState(
            chainAsset: asset, wallet: wallet, dataValidatingFactory: validation.factory,
            candidate: candidate, delegation: ParachainStakingDelegation(owner: owner, amount: 10000),
            callFactory: calls
        )
        state.setStateListener(output)
        return state
    }

    func top(_ amounts: [BigUInt]) -> ParachainStakingDelegations {
        ParachainStakingDelegations(delegations: amounts.enumerated().map {
            ParachainStakingDelegation(owner: Data(repeating: UInt8($0.offset + 20), count: 32), amount: $0.element)
        })
    }

    func handle(_ mode: Mode) throws -> UnbondStateHandle {
        switch mode {
        case .relay:
            let state = try relay()
            return UnbondStateHandle(
                state: state,
                fee: state.didReceiveFee(result:),
                account: state.didReceiveAccountInfo(result:)
            )
        case .pool:
            let state = try pool()
            return UnbondStateHandle(
                state: state,
                fee: state.didReceiveFee(result:),
                account: state.didReceiveAccountInfo(result:)
            )
        case .parachain:
            let state = try parachain()
            return UnbondStateHandle(
                state: state,
                fee: state.didReceiveFee(result:),
                account: state.didReceiveAccountInfo(result:)
            )
        }
    }

    func build(_ state: StakingUnbondSetupViewModelState) throws -> SelectConfirmBuilder {
        calls.clear()
        let builder = SelectConfirmBuilder()
        let result = try XCTUnwrap(state.builderClosure)(builder)
        XCTAssertTrue(result === builder)
        return builder
    }

    func check(
        _ state: StakingUnbondSetupViewModelState, at index: Int, _ problem: String?,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        validation.check(state.validators(using: validation.locale)[index], problem, file: file, line: line)
    }
}
