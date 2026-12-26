import Foundation
import BigInt

struct FeeDetails: Codable {
    let baseFee: BigUInt
    let lenFee: BigUInt
    let adjustedWeightFee: BigUInt

    init(
        baseFee: BigUInt,
        lenFee: BigUInt,
        adjustedWeightFee: BigUInt
    ) {
        self.baseFee = baseFee
        self.lenFee = lenFee
        self.adjustedWeightFee = adjustedWeightFee
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let baseFeeHex = try container.decode(String.self, forKey: .baseFee)
        let lenFeeHex = try container.decode(String.self, forKey: .lenFee)
        let adjustedWeightFeeHex = try container.decode(String.self, forKey: .adjustedWeightFee)

        guard let baseFeeValue = BigUInt.fromHexString(baseFeeHex) else {
            throw DecodingError.dataCorruptedError(
                forKey: .baseFee, in: container, debugDescription: "Invalid hexadecimal fee amount"
            )
        }
        baseFee = baseFeeValue
        guard let lenFeeValue = BigUInt.fromHexString(lenFeeHex) else {
            throw DecodingError.dataCorruptedError(
                forKey: .lenFee, in: container, debugDescription: "Invalid hexadecimal fee amount"
            )
        }
        lenFee = lenFeeValue
        guard let adjustedWeightFeeValue = BigUInt.fromHexString(adjustedWeightFeeHex) else {
            throw DecodingError.dataCorruptedError(
                forKey: .adjustedWeightFee, in: container, debugDescription: "Invalid hexadecimal fee amount"
            )
        }
        adjustedWeightFee = adjustedWeightFeeValue
    }
}

struct RuntimeDispatchInfo: Codable {
    let inclusionFee: FeeDetails

    var fee: String {
        "\(inclusionFee.baseFee + inclusionFee.lenFee + inclusionFee.adjustedWeightFee)"
    }

    init(feeValue: BigUInt) {
        inclusionFee = FeeDetails(baseFee: feeValue, lenFee: .zero, adjustedWeightFee: .zero)
    }
}
