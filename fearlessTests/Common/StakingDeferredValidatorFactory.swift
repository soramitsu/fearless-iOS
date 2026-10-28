import BigInt
import SoraFoundation
import SSFModels
@testable import fearless

final class StakingDeferredValidatorFactory: StakingDataValidatingFactoryProtocol {
    let real = StakingValidatorFixture()
    var delegates: [DataValidatingDelegate] = []
    var view: (ControllerBackedProtocol & Localizable)? {
        real.view
    }

    var basePresentable: BaseErrorPresentable {
        real.presenter
    }

    private func deferred() -> DataValidating {
        WarningConditionViolation(onWarning: { [weak self] delegate in
            self?.delegates.append(delegate)
        }, preservesCondition: { false })
    }

    func canUnbond(amount: Decimal?, bonded: Decimal?, locale: Locale) -> DataValidating {
        real.factory.canUnbond(amount: amount, bonded: bonded, locale: locale)
    }

    func canRebond(amount: Decimal?, unbonding: Decimal?, locale: Locale) -> DataValidating {
        real.factory.canRebond(amount: amount, unbonding: unbonding, locale: locale)
    }

    func has(controller: ChainAccountResponse?, for address: AccountAddress, locale: Locale) -> DataValidating {
        _ = real.factory.has(controller: controller, for: address, locale: locale)
        return deferred()
    }

    func has(stash: ChainAccountResponse?, for address: AccountAddress, locale: Locale) -> DataValidating {
        real.factory.has(stash: stash, for: address, locale: locale)
    }

    func unbondingsLimitNotReached(_ count: Int?, locale: Locale) -> DataValidating {
        real.factory.unbondingsLimitNotReached(count, locale: locale)
    }

    func controllerBalanceIsNotZero(_ balance: Decimal?, locale: Locale) -> DataValidating {
        real.factory.controllerBalanceIsNotZero(balance, locale: locale)
    }

    func canNominate(
        amount: Decimal?,
        minimalBalance: Decimal?,
        minNominatorBond: Decimal?,
        locale: Locale
    ) -> DataValidating {
        real.factory.canNominate(
            amount: amount,
            minimalBalance: minimalBalance,
            minNominatorBond: minNominatorBond,
            locale: locale
        )
    }

    func rewardIsHigherThanFee(
        reward: Decimal?,
        fee: Decimal?,
        locale: Locale
    ) -> DataValidating {
        real.factory.rewardIsHigherThanFee(reward: reward, fee: fee, locale: locale)
    }

    func stashIsNotKilledAfterUnbonding(
        amount: Decimal?,
        bonded: Decimal?,
        minimumAmount: Decimal?,
        locale: Locale
    ) -> DataValidating {
        real.factory.stashIsNotKilledAfterUnbonding(
            amount: amount,
            bonded: bonded,
            minimumAmount: minimumAmount,
            locale: locale
        )
    }

    func ledgerNotExist(
        stakingLedger: StakingLedger?,
        locale: Locale
    ) -> DataValidating {
        real.factory.ledgerNotExist(stakingLedger: stakingLedger, locale: locale)
    }

    func hasRedeemable(stakingLedger: StakingLedger?, in era: UInt32?, locale: Locale) -> DataValidating {
        real.factory.hasRedeemable(stakingLedger: stakingLedger, in: era, locale: locale)
    }

    func maxNominatorsCountNotApplied(
        counterForNominators: UInt32?,
        maxNominatorsCount: UInt32?,
        hasExistingNomination: Bool,
        locale: Locale
    ) -> DataValidating {
        _ = real.factory.maxNominatorsCountNotApplied(
            counterForNominators: counterForNominators,
            maxNominatorsCount: maxNominatorsCount,
            hasExistingNomination: hasExistingNomination,
            locale: locale
        )
        return deferred()
    }

    func bondAtLeastMinStaking(
        asset: AssetModel,
        amount: Decimal?,
        minNominatorBond: Decimal?,
        locale: Locale
    ) -> DataValidating {
        real.factory.bondAtLeastMinStaking(
            asset: asset,
            amount: amount,
            minNominatorBond: minNominatorBond,
            locale: locale
        )
    }

    func createPoolName(complite: Bool?, locale: Locale) -> DataValidating {
        real.factory.createPoolName(complite: complite, locale: locale)
    }

    func poolsLimitNotReached(
        existingPoolsCount: UInt32?,
        maximumPoolsCount: UInt32?,
        locale: Locale
    ) -> DataValidating {
        real.factory.poolsLimitNotReached(
            existingPoolsCount: existingPoolsCount,
            maximumPoolsCount: maximumPoolsCount,
            locale: locale
        )
    }

    func isNotAlreadyController(
        stashItem: StashItem?,
        chosenAccount: ChainAccountResponse?,
        locale: Locale
    ) -> DataValidating {
        real.factory.isNotAlreadyController(stashItem: stashItem, chosenAccount: chosenAccount, locale: locale)
    }
}
