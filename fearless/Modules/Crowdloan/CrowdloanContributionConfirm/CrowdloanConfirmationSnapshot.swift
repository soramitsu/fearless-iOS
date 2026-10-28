import BigInt
import Foundation
import SSFModels

struct CrowdloanConfirmationSnapshot {
    let contribution: BigUInt?
    let spending: BigUInt
    let inputAmount: Decimal
    let fee: Decimal?
    let balance: Decimal?
    let totalBalance: BigUInt?
    let minimumContribution: BigUInt?
    let minimumBalance: BigUInt?
    let crowdloan: Crowdloan?
    let metadata: CrowdloanMetadata?
    let displayInfo: CrowdloanDisplayInfo?

    func validators(
        factory: CrowdloanDataValidatorFactoryProtocol,
        chainAsset: ChainAsset,
        locale: Locale,
        onFeeError: @escaping () -> Void
    ) -> [DataValidating] {
        [
            factory.crowdloanIsNotPrivate(crowdloan: crowdloan, locale: locale),
            factory.has(fee: fee, locale: locale, onError: onFeeError),
            factory.canPayFeeAndAmount(balance: balance, fee: fee, spendingAmount: inputAmount, locale: locale),
            factory.contributesAtLeastMinContribution(
                contribution: contribution, minimumBalance: minimumContribution, locale: locale
            ),
            factory.capNotExceeding(
                contribution: contribution, raised: crowdloan?.fundInfo.raised, cap: crowdloan?.fundInfo.cap,
                locale: locale
            ),
            factory.crowdloanIsNotCompleted(
                crowdloan: crowdloan, metadata: metadata, displayInfo: displayInfo, locale: locale
            ),
            factory.exsitentialDepositIsNotViolated(
                spendingAmount: spending, totalAmount: totalBalance, minimumBalance: minimumBalance,
                locale: locale, chainAsset: chainAsset, canProceedIfViolated: false
            )
        ]
    }
}
