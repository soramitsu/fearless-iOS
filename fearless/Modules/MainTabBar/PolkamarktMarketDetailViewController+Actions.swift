import BigInt
import Foundation
import RobinHood
import SoraKeystore
import SSFModels
import SSFRuntimeCodingService
import SSFStorageQueryKit
import SSFUtils
import UIKit

extension PolkamarktMarketDetailViewController {
    func requestTrade(isBuy: Bool, outcome: PolkamarktOutcome) {
        guard market.displayStatus(currentBlock: currentBlock).isOpen else {
            presentMessage(title: "Market closed", message: "This market is closed at the current SORA block.")
            return
        }
        guard capabilities.canTrade else {
            presentMessage(
                title: "Trading unavailable",
                message: capabilities.tradingUnavailableReason ?? "No supported runtime route is available."
            )
            return
        }
        guard MultiChainFeaturePolicy.current.polkamarktMutationsEnabled else {
            presentMessage(title: "Actions paused", message: PolkamarktServiceError.actionsPaused.localizedDescription)
            return
        }
        guard let accountCapability else {
            presentMessage(
                title: "Balances unavailable",
                message: "Wait for the current SORA KUSD and XOR balances to finish loading."
            )
            return
        }
        let initialCollateralRequirement = isBuy ? BigUInt(1) : nil
        if let reason = accountCapability.failureReason(requiredCollateral: initialCollateralRequirement) {
            presentMessage(title: "Action unavailable", message: reason)
            return
        }
        guard let rpc = service.rpcClient,
              let mutationService = PolkamarktMutationService(
                  wallet: service.wallet,
                  chain: service.chain,
                  capabilities: capabilities
              ) else {
            presentMessage(title: "Cannot sign", message: PolkamarktServiceError.watchOnly.localizedDescription)
            return
        }

        presentTradeInput(isBuy: isBuy, outcome: outcome, rpc: rpc, mutationService: mutationService)
    }

    private func presentTradeInput(
        isBuy: Bool, outcome: PolkamarktOutcome,
        rpc: PolkamarktRPCClient, mutationService: PolkamarktMutationService
    ) {
        let alert = UIAlertController(
            title: isBuy ? "Buy \(outcome.rawValue)" : "Sell \(outcome.rawValue)",
            message: isBuy ? "Enter KUSD collateral." : "Enter outcome shares.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.keyboardType = .decimalPad
            field.placeholder = isBuy ? "KUSD amount" : "Share amount"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Get quote", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            self.quoteTrade(
                text: alert?.textFields?.first?.text,
                isBuy: isBuy,
                outcome: outcome,
                rpc: rpc,
                mutationService: mutationService
            )
        })
        present(alert, animated: true)
    }

    func quoteTrade(
        text: String?, isBuy: Bool, outcome: PolkamarktOutcome,
        rpc: PolkamarktRPCClient, mutationService: PolkamarktMutationService
    ) {
        guard let text,
              let decimal = PolkamarktDisplayFormatting.decimal(text),
              decimal > .zero,
              let planks = decimal.toSubstrateAmount(precision: Int16(PolkamarktConstants.precision)),
              planks > .zero else {
            presentMessage(title: "Invalid amount", message: "Enter a positive decimal amount.")
            return
        }
        Task {
            do {
                let (mutation, quoteSummary) = try await Self.tradeQuote(
                    isBuy: isBuy, marketId: self.market.marketId, outcome: outcome, planks: planks, rpc: rpc
                )
                let fee = try await mutationService.estimateFee(for: mutation)
                await MainActor.run {
                    self.confirm(
                        mutation: mutation,
                        mutationService: mutationService,
                        requiredFee: BigUInt(fee.fee, radix: 10) ?? .zero,
                        summary: "\(quoteSummary)\nSORA network fee: \(Self.natural(fee.fee)) XOR"
                    )
                }
            } catch {
                await MainActor.run {
                    self.presentMessage(title: "Quote unavailable", message: error.localizedDescription)
                }
            }
        }
    }

    private func confirm(
        mutation: PolkamarktMutation,
        mutationService: PolkamarktMutationService,
        requiredFee: BigUInt,
        summary: String
    ) {
        let alert = UIAlertController(
            title: "Confirm on SORA",
            message: "KUSD collateral · XOR fees\n\n\(summary)",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Confirm", style: .default) { [weak self] _ in
            Task {
                do {
                    guard MultiChainFeaturePolicy.current.polkamarktMutationsEnabled else {
                        throw PolkamarktServiceError.actionsPaused
                    }
                    guard let self else { return }
                    let capability = await self.service.accountCapability()
                    if let reason = capability.failureReason(
                        requiredCollateral: mutation.requiredCollateral,
                        requiredFee: requiredFee
                    ) {
                        throw PolkamarktServiceError.unavailable(reason)
                    }
                    let hash = try await mutationService.submit(mutation)
                    await MainActor.run {
                        self.presentMessage(title: "Submitted", message: "SORA extrinsic \(hash)")
                    }
                } catch {
                    await MainActor.run {
                        self?.presentMessage(title: "Transaction failed", message: error.localizedDescription)
                    }
                }
            }
        })
        present(alert, animated: true)
    }

    func requestClaim(creator: Bool) {
        guard MultiChainFeaturePolicy.current.polkamarktMutationsEnabled else {
            presentMessage(title: "Actions paused", message: PolkamarktServiceError.actionsPaused.localizedDescription)
            return
        }
        guard let accountCapability else {
            presentMessage(
                title: "Balances unavailable",
                message: "Wait for the current SORA KUSD and XOR balances to finish loading."
            )
            return
        }
        if let reason = accountCapability.failureReason() {
            presentMessage(title: "Claim unavailable", message: reason)
            return
        }
        guard let claimable else {
            presentMessage(
                title: "Claim unavailable",
                message: "No authoritative runtime claim is available for this account."
            )
            return
        }
        let amount = creator ? claimable.creatorFees : claimable.effectiveTraderPayout
        guard (BigUInt(amount, radix: 10) ?? .zero) > .zero else {
            presentMessage(title: "Nothing to claim", message: "The runtime reports no claimable KUSD for this action.")
            return
        }
        guard !creator || claimable.isCreator else {
            presentMessage(title: "Creator claim unavailable", message: "This SORA account is not the market creator.")
            return
        }
        guard let mutationService = PolkamarktMutationService(
            wallet: service.wallet,
            chain: service.chain,
            capabilities: capabilities
        ) else {
            presentMessage(title: "Cannot sign", message: PolkamarktServiceError.watchOnly.localizedDescription)
            return
        }
        estimateClaim(creator: creator, amount: amount, mutationService: mutationService)
    }

    private func estimateClaim(creator: Bool, amount: String, mutationService: PolkamarktMutationService) {
        let mutation: PolkamarktMutation = creator
            ? .claimCreator(marketId: market.marketId)
            : .claimTrader(marketId: market.marketId)

        Task {
            do {
                let fee = try await mutationService.estimateFee(for: mutation)
                await MainActor.run {
                    self.confirm(
                        mutation: mutation,
                        mutationService: mutationService,
                        requiredFee: BigUInt(fee.fee, radix: 10) ?? .zero,
                        summary: "Claim \(Self.natural(amount)) KUSD\nSORA network fee: \(Self.natural(fee.fee)) XOR"
                    )
                }
            } catch {
                await MainActor.run {
                    self.presentMessage(title: "Claim unavailable", message: error.localizedDescription)
                }
            }
        }
    }
}
