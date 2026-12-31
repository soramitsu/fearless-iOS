import Foundation
import SoraFoundation
import BigInt
import SSFModels

protocol BaseDataValidatingFactoryProtocol: AnyObject {
    var view: (ControllerBackedProtocol & Localizable)? { get }
    var basePresentable: BaseErrorPresentable { get }

    func canPayFeeAndAmount(
        balance: Decimal?,
        fee: Decimal?,
        spendingAmount: Decimal?,
        locale: Locale
    ) -> DataValidating

    func canPayFee(
        balance: Decimal?,
        fee: Decimal?,
        locale: Locale
    ) -> DataValidating

    func has(fee: Decimal?, locale: Locale, onError: (() -> Void)?) -> DataValidating

    func exsitentialDepositIsNotViolated(
        spendingAmount: BigUInt?,
        totalAmount: BigUInt?,
        minimumBalance: BigUInt?,
        locale: Locale,
        chainAsset: ChainAsset,
        canProceedIfViolated: Bool
    ) -> DataValidating
}

extension BaseDataValidatingFactoryProtocol {
    func canPayFeeAndAmount(
        balance: Decimal?,
        fee: Decimal?,
        spendingAmount: Decimal?,
        locale: Locale
    ) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            guard let view = self?.view else {
                return
            }

            self?.basePresentable.presentAmountTooHigh(from: view, locale: locale)

        }, preservesCondition: {
            let amount = spendingAmount ?? 0

            if let balance = balance,
               let fee = fee {
                return amount + fee <= balance
            } else {
                return false
            }
        })
    }

    func canPayFee(
        balance: Decimal?,
        fee: Decimal?,
        locale: Locale
    ) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            guard let view = self?.view else {
                return
            }

            self?.basePresentable.presentFeeTooHigh(from: view, locale: locale)

        }, preservesCondition: {
            if let balance = balance,
               let fee = fee {
                return fee <= balance
            } else {
                return false
            }
        })
    }

    func has(fee: Decimal?, locale: Locale, onError: (() -> Void)?) -> DataValidating {
        ErrorConditionViolation(onError: { [weak self] in
            defer {
                onError?()
            }

            guard let view = self?.view else {
                return
            }

            self?.basePresentable.presentFeeNotReceived(from: view, locale: locale)
        }, preservesCondition: { fee != nil })
    }

    func exsitentialDepositIsNotViolated(
        spendingAmount: BigUInt?,
        totalAmount: BigUInt?,
        minimumBalance: BigUInt?,
        locale: Locale,
        chainAsset: ChainAsset,
        canProceedIfViolated: Bool = true
    ) -> DataValidating {
        let preservesCondition = {
            guard let spendingAmount else { return true }
            if chainAsset.chainAssetType == .ormlChain {
                return true
            }
            guard let totalAmount, let minimumBalance, totalAmount >= spendingAmount else { return false }
            return totalAmount - spendingAmount >= minimumBalance
        }
        let deposit = Decimal.fromSubstrateAmount(
            minimumBalance ?? .zero, precision: Int16(chainAsset.asset.precision)
        ) ?? .zero
        let depositValue = "\(deposit) \(chainAsset.asset.symbolUppercased)"
        if !canProceedIfViolated {
            return ErrorConditionViolation(onError: { [weak self] in
                guard let self, let view = self.view else { return }
                self.basePresentable.presentExistentialDepositError(
                    existentianDepositValue: depositValue, from: view, locale: locale
                )
            }, preservesCondition: preservesCondition)
        }
        return WarningConditionViolation(onWarning: { [weak self] delegate in
            guard let self, let view = self.view else { return }
            self.basePresentable.presentExistentialDepositWarning(
                existentianDepositValue: depositValue, from: view,
                action: { delegate.didCompleteWarningHandling() }, locale: locale
            )
        }, preservesCondition: preservesCondition)
    }
}
