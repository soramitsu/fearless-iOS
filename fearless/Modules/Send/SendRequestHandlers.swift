import Foundation
import BigInt
import SSFModels

final class SendFeeEstimationListener: TransferFeeEstimationListener {
    private let receive: (Swift.Result<RuntimeDispatchInfo, Error>) -> Void

    init(receive: @escaping (Swift.Result<RuntimeDispatchInfo, Error>) -> Void) {
        self.receive = receive
    }

    func didReceiveFee(fee: BigUInt) {
        receive(.success(RuntimeDispatchInfo(feeValue: fee)))
    }

    func didReceiveFeeError(feeError: Error) {
        receive(.failure(feeError))
    }
}

final class SendAccountInfoHandler: AccountInfoSubscriptionAdapterHandler {
    private let receive: (Swift.Result<AccountInfo?, Error>, AccountId, ChainAsset) -> Void

    init(receive: @escaping (Swift.Result<AccountInfo?, Error>, AccountId, ChainAsset) -> Void) {
        self.receive = receive
    }

    func handleAccountInfo(result: Swift.Result<AccountInfo?, Error>, accountId: AccountId, chainAsset: ChainAsset) {
        receive(result, accountId, chainAsset)
    }
}
