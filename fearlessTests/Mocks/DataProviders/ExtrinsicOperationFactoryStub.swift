import Foundation
@testable import fearless
import RobinHood
import BigInt

final class ExtrinsicOperationFactoryStub: ExtrinsicOperationFactoryProtocol {
    func createGenesisBlockHashOperation() -> BaseOperation<String> {
        return BaseOperation()
    }
    
    

    func estimateFeeOperation(
        _ closure: @escaping ExtrinsicBuilderIndexedClosure,
        numberOfExtrinsics: Int
    ) -> CompoundOperationWrapper<[FeeExtrinsicResult]> {
        let feeDetails = FeeDetails(
            baseFee: BigUInt(stringLiteral: "10000000000"),
            lenFee: BigUInt(stringLiteral: "0"),
            adjustedWeightFee: BigUInt(stringLiteral: "10005000")
        )
        let totalFee = feeDetails.baseFee + feeDetails.lenFee + feeDetails.adjustedWeightFee
        let dispatchInfo = RuntimeDispatchInfo(feeValue: totalFee)

        return CompoundOperationWrapper.createWithResult([.success(dispatchInfo)])
    }
}
