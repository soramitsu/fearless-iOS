import SoraFoundation
import UIKit
@testable import fearless

enum StakingConfirmationLayoutFixture {
    static func unbond(
        name: String? = "Alice",
        collator: String? = "Validator",
        stake: Bool = true,
        hints: [String] = ["First", "Second"]
    ) -> StakingUnbondConfirmViewModel {
        StakingUnbondConfirmViewModel(
            senderAddress: "new-address", senderIcon: nil, senderName: name,
            collatorName: collator, collatorIcon: nil,
            stakeAmountViewModel: stake ? LocalizableResource { _ in amount() } : nil,
            amountString: LocalizableResource { "amount-" + $0.identifier },
            hints: LocalizableResource { locale in hints.map { TitleIconViewModel(
                title: $0 + "-" + locale.identifier,
                icon: nil
            ) } }
        )
    }

    static func redeem(
        name: String? = "Alice",
        collator: String? = "Validator",
        stake: Bool = true
    ) -> StakingRedeemConfirmationViewModel {
        StakingRedeemConfirmationViewModel(
            senderAddress: "new-address", senderIcon: nil, senderName: name,
            stakeAmountViewModel: stake ? LocalizableResource { _ in amount() } : nil,
            amountString: LocalizableResource { "amount-" + $0.identifier },
            title: LocalizableResource { "title-" + $0.identifier },
            collatorName: collator, collatorIcon: nil
        )
    }

    static func rebond(name: String? = "Alice") -> StakingRebondConfirmationViewModel {
        StakingRebondConfirmationViewModel(
            senderAddress: "new-address", senderIcon: nil, senderName: name,
            amount: LocalizableResource { "amount-" + $0.identifier }
        )
    }

    static func amount() -> StakeAmountViewModel {
        StakeAmountViewModel(
            amountTitle: NSAttributedString(string: "10 DOT"),
            iconViewModel: nil,
            color: nil
        )
    }

    static func asset(price: String? = "$25") -> AssetBalanceViewModel {
        AssetBalanceViewModel(
            symbol: "DOT",
            balance: "10",
            fiatBalance: nil,
            price: price,
            iconViewModel: nil,
            selectable: false
        )
    }

    static func unbonding(_ name: String, interval: TimeInterval?) -> UnbondingItemViewModel {
        UnbondingItemViewModel(
            addressOrName: name, daysLeftText: NSAttributedString(string: ""), tokenAmountText: "10 DOT",
            usdAmountText: "$25", timeInterval: interval, locale: Locale(identifier: "en")
        )
    }

    static func labels(in view: UIView) -> [String] {
        (view as? UILabel).flatMap { $0.text }.map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
    }
}
