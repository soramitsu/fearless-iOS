import Foundation
@testable import fearless

final class CrossChainValidationGate: SendDataValidatingFactory {
    var pending: [DataValidatingDelegate] = []

    init() { super.init(presentable: CrossChainRouterProbe()) }

    override func canPayFeeAndAmount(
        balanceType _: BalanceType,
        feeAndTip _: Decimal?,
        sendAmount _: Decimal?,
        locale _: Locale
    ) -> DataValidating {
        WarningConditionViolation(
            onWarning: { [weak self] in self?.pending.append($0) },
            preservesCondition: { false }
        )
    }
}
