import BigInt
import Foundation
import SSFExtrinsicKit
import SSFModels
import SSFXCM
@testable import fearless

final class CrossChainInteractorOutputProbe: CrossChainInteractorOutput {
    var balances: [Result<AccountInfo?, Error>] = []
    var minimums: [Result<BigUInt, Error>] = []
    var origins: [SSFExtrinsicKit.FeeExtrinsicResult] = []
    var destinations: [Result<DestXcmFee, Error>] = []
    var originDelivered: (() -> Void)?
    var destinationDelivered: (() -> Void)?
    var setupWasOnMain = false
    var onSetup: (() -> Void)?
    func didReceiveOriginFee(result: SSFExtrinsicKit.FeeExtrinsicResult) { origins.append(result); originDelivered?() }
    func didReceiveDestinationFee(result: Result<DestXcmFee, Error>) {
        destinations.append(result); destinationDelivered?()
    }

    func didSetup() { setupWasOnMain = Thread.isMainThread; onSetup?() }
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, accountId _: Data, chainAsset _: ChainAsset) {
        balances.append(result)
    }

    func didReceiveAvailableDestChainAssets(_: [ChainAsset]) {}
    func didReceiveOrigin(chainAssets _: [ChainAsset]) {}
    func didReceiveExistentialDeposit(result: Result<BigUInt, Error>) { minimums.append(result) }
    func didReceiveDestinationAccountInfo(accountInfo _: AccountInfo?) {}
    func didReceiveDestinationAccountInfoError(error _: Error) {}
    func didReceiveDestinationExistentialDeposit(result _: Result<BigUInt, Error>) {}
    func didReceiveAssetAccountInfo(assetAccountInfo _: AssetAccountInfo?) {}
    func didReceiveAssetAccountInfoError(error _: Error) {}
}
