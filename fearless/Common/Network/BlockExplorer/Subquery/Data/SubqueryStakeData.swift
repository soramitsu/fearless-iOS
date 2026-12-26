import Foundation
import SSFUtils
import BigInt
import SSFModels

struct SubqueryStakeChangeData {
    let eventId: String
    let timestamp: Int64
    let address: AccountAddress
    let amount: BigUInt
    let accumulatedAmount: BigUInt
    let type: SubqueryStakeChangeType

    enum SubqueryStakeChangeType: String {
        case bonded
        case unbonded
        case slashed
        case rewarded
    }

    init?(from json: JSON?) {
        guard
            let json = json,
            let eventId = json.id?.stringValue,
            let timestampString = json.timestamp?.stringValue,
            let timestamp = Int64(timestampString),
            let address = json.address?.stringValue,
            let amountString = json.amount?.stringValue,
            !amountString.isEmpty,
            amountString.utf8.allSatisfy({ (48 ... 57).contains($0) }),
            let amount = BigUInt(string: amountString),
            let accumulatedAmountString = json.accumulatedAmount?.stringValue,
            !accumulatedAmountString.isEmpty,
            accumulatedAmountString.utf8.allSatisfy({ (48 ... 57).contains($0) }),
            let accumulatedAmount = BigUInt(string: accumulatedAmountString),
            let typeString = json.type?.stringValue,
            let type = SubqueryStakeChangeType(rawValue: typeString)
        else { return nil }

        self.eventId = eventId
        self.timestamp = timestamp
        self.address = address
        self.amount = amount
        self.accumulatedAmount = accumulatedAmount
        self.type = type
    }
}

extension SubqueryStakeChangeData.SubqueryStakeChangeType {
    func title(for locale: Locale) -> String {
        switch self {
        case .bonded:
            return R.string.localizable.stakingBondMore_v190(preferredLanguages: locale.rLanguages)
        case .unbonded:
            return R.string.localizable.stakingUnbond_v190(preferredLanguages: locale.rLanguages)
        case .rewarded:
            return R.string.localizable.stakingReward(preferredLanguages: locale.rLanguages)
        case .slashed:
            return R.string.localizable.stakingSlash(preferredLanguages: locale.rLanguages)
        }
    }
}
