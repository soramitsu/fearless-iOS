import BigInt
import Foundation
import IrohaCrypto
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class SelectConfirmOutput: SelectValidatorsConfirmModelStateListener {
    var errors: [Error] = []
    var confirmationCount = 0
    var feeCount = 0
    var hintCount = 0
    var events: [String] = []
    var onConfirmation: (() -> Void)?

    func didReceiveError(error: Error) {
        errors.append(error)
    }

    func didStartNomination() {
        events.append("started")
    }

    func didCompleteNomination(txHash: String) {
        events.append("completed:" + txHash)
    }

    func didFailNomination(error: Error) {
        errors.append(error); events.append("failed")
    }

    func feeParametersUpdated() {
        events.append("estimate")
    }

    func provideConfirmationState(viewModelState _: SelectValidatorsConfirmViewModelState) {
        confirmationCount += 1
        onConfirmation?()
    }

    func provideHints(viewModelState _: SelectValidatorsConfirmViewModelState) {
        hintCount += 1
    }

    func provideFee(viewModelState _: SelectValidatorsConfirmViewModelState) {
        feeCount += 1
    }

    func provideAsset(viewModelState _: SelectValidatorsConfirmViewModelState) {
        events.append("asset")
    }
}

final class SelectConfirmCallProbe: SubstrateCallFactoryDefault {
    struct Bond {
        let amount: BigUInt
        let controller: String
        let reward: RewardDestination<String>
    }

    struct Delegation {
        let candidate: Data
        let amount: BigUInt
        let candidateCount: UInt32
        let delegatorCount: UInt32
    }

    var bonds: [Bond] = []
    var nominations: [[String]] = []
    var poolNominations: [(UInt32, [String])] = []
    var delegations: [Delegation] = []
    var error: Error?

    init() {
        super.init(runtimeService: DummyRuntimeProvider())
    }

    override func bond(
        amount: BigUInt, controller: String, rewardDestination: RewardDestination<String>, chainAsset _: ChainAsset
    ) throws -> any RuntimeCallable {
        if let error {
            throw error
        }
        bonds.append(Bond(amount: amount, controller: controller, reward: rewardDestination))
        return RuntimeCall(moduleName: "recorded", callName: "bond")
    }

    override func nominate(targets: [SelectedValidatorInfo], chainAsset _: ChainAsset) throws -> any RuntimeCallable {
        if let error {
            throw error
        }
        nominations.append(targets.map(\.address))
        return RuntimeCall(moduleName: "recorded", callName: "nominate")
    }

    override func poolNominate(poolId: UInt32, targets: [SelectedValidatorInfo]) throws -> any RuntimeCallable {
        if let error {
            throw error
        }
        poolNominations.append((poolId, targets.map(\.address)))
        return RuntimeCall(moduleName: "recorded", callName: "poolNominate")
    }

    override func delegate(
        candidate: Data, amount: BigUInt, candidateDelegationCount: UInt32, delegationCount: UInt32
    ) -> any RuntimeCallable {
        delegations.append(Delegation(
            candidate: candidate, amount: amount, candidateCount: candidateDelegationCount,
            delegatorCount: delegationCount
        ))
        return RuntimeCall(moduleName: "recorded", callName: "delegate")
    }
}

final class SelectConfirmBuilder: ExtrinsicBuilderProtocol {
    var calls: [String] = []
    var failure: Error?
    func adding<T: RuntimeCallable>(call: T) throws -> Self {
        if let failure {
            throw failure
        }
        calls.append(call.callName)
        return self
    }

    func with<A: Codable>(address _: A) throws -> Self {
        self
    }

    func with(nonce _: UInt32) -> Self {
        self
    }

    func with(era _: Era, blockHash _: String) -> Self {
        self
    }

    func with(tip _: BigUInt) -> Self {
        self
    }

    func with(appId _: BigUInt) -> Self {
        self
    }

    func with(shouldUseAtomicBatch _: Bool) -> Self {
        self
    }

    func adding(rawCall _: Data) throws -> Self {
        throw URLError(.unsupportedURL)
    }

    func signing(
        by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata
    ) throws -> Self {
        throw URLError(.unsupportedURL)
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw URLError(.unsupportedURL)
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw URLError(.unsupportedURL)
    }
}

struct SelectConfirmHandle {
    let state: SelectValidatorsConfirmViewModelState
    let setup: () -> Void
    let fee: (RuntimeDispatchInfo) -> Void
    let account: (Swift.Result<AccountInfo?, Error>) -> Void
    let feeError: (Error) -> Void
    let started: () -> Void
    let completed: (String) -> Void
    let failed: (Error) -> Void
}
