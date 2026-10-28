import SSFModels
import UIKit

final class DemeterPoolDetailViewController: UITableViewController {
    private let wallet: MetaAccountModel
    private let chain: ChainModel
    private let pool: DemeterPool
    private let token: DemeterRewardToken?
    private let position: DemeterAccountPosition?
    private let capabilities: DemeterRuntimeCapabilities
    private let onMutation: () -> Void

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        pool: DemeterPool,
        token: DemeterRewardToken?,
        position: DemeterAccountPosition?,
        capabilities: DemeterRuntimeCapabilities,
        onMutation: @escaping () -> Void
    ) {
        self.wallet = wallet
        self.chain = chain
        self.pool = pool
        self.token = token
        self.position = position
        self.capabilities = capabilities
        self.onMutation = onMutation
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let symbol = DemeterFormatting.symbol(for: pool.identity.poolAssetId, in: chain)
        title = "\(pool.identity.isFarm ? "Farm" : "Stake") \(symbol)"
        tableView.backgroundColor = R.color.colorBlack19()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "DemeterDetail")
    }

    override func numberOfSections(in _: UITableView) -> Int { 3 }

    override func tableView(_: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["Pool", "Your position", "Actions"][safe: section]
    }

    override func tableView(_: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 4 : (section == 1 ? 2 : 3)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "DemeterDetail", for: indexPath)
        var config = cell.defaultContentConfiguration()
        config.textProperties.color = R.color.colorWhite() ?? .white
        config.secondaryTextProperties.color = R.color.colorLightGray() ?? .lightGray
        cell.backgroundColor = R.color.colorWhite8()
        cell.selectionStyle = .none
        cell.accessoryType = .none
        let poolSymbol = DemeterFormatting.symbol(for: pool.identity.poolAssetId, in: chain)
        let rewardSymbol = DemeterFormatting.symbol(for: pool.identity.rewardAssetId, in: chain)

        if indexPath.section == 0 {
            let apr = DemeterFormatting.apr(pool: pool, token: token, wallet: wallet, chain: chain)
            let tvl = DemeterFormatting.tvl(pool: pool, wallet: wallet, chain: chain)
            let poolAmount = DemeterFormatting.naturalString(
                pool.totalTokensInPool, assetId: pool.identity.poolAssetId, chain: chain
            )
            let fallbackTVL = "\(poolAmount) \(poolSymbol) · fiat price unavailable"
            let rows = [
                ("Protocol", "SORA · Demeter Farming · XOR network fees"),
                ("Rewards", rewardSymbol),
                ("APR", apr.map { "\(NSDecimalNumber(decimal: $0).stringValue)%" } ?? "Price unavailable"),
                ("TVL", tvl.map { "$\(NSDecimalNumber(decimal: $0).stringValue)" } ?? fallbackTVL)
            ]
            config.text = rows[indexPath.row].0
            config.secondaryText = rows[indexPath.row].1
        } else if indexPath.section == 1 {
            config.text = indexPath.row == 0 ? "Deposited" : "Claimable rewards"
            let raw = indexPath.row == 0 ? (position?.pooledTokens ?? "0") : (position?.rewards ?? "0")
            let assetId = indexPath.row == 0 ? pool.identity.poolAssetId : pool.identity.rewardAssetId
            let symbol = indexPath.row == 0 ? poolSymbol : rewardSymbol
            config.secondaryText = "\(DemeterFormatting.naturalString(raw, assetId: assetId, chain: chain)) \(symbol)"
        } else {
            config.text = ["Deposit", "Withdraw", "Claim rewards"][indexPath.row]
            if indexPath.row == 0, pool.isRemoved {
                config.secondaryText = "This pool is closed to new deposits."
            } else {
                config.secondaryText = capabilities.canMutate
                    ? "Review amount and estimated XOR fee"
                    : capabilities.unavailableReason
                cell.accessoryType = .disclosureIndicator
                cell.selectionStyle = .default
            }
        }
        cell.contentConfiguration = config
        return cell
    }

    override func tableView(_: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 2 else { return }
        if indexPath.row == 2 {
            transact(.claim(pool: pool))
        } else {
            requestAmount(deposit: indexPath.row == 0)
        }
    }

    private func requestAmount(deposit: Bool) {
        guard !deposit || !pool.isRemoved else {
            presentMessage(title: "Pool closed", message: "Withdrawals and claims remain available.")
            return
        }
        let symbol = DemeterFormatting.symbol(for: pool.identity.poolAssetId, in: chain)
        let alert = UIAlertController(
            title: deposit ? "Deposit \(symbol)" : "Withdraw \(symbol)",
            message: "Enter a positive amount. The SORA network fee is paid in XOR.",
            preferredStyle: .alert
        )
        alert.addTextField { $0.keyboardType = .decimalPad }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Review", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let input = alert?.textFields?.first?.text,
                  let value = Decimal(string: input, locale: Locale(identifier: "en_US_POSIX")),
                  value > .zero,
                  let amount = value.toSubstrateAmount(
                      precision: Int16(DemeterFormatting.precision(for: self.pool.identity.poolAssetId, in: self.chain))
                  ) else {
                self?.presentMessage(title: "Invalid amount", message: "Enter a positive decimal amount.")
                return
            }
            self.transact(
                deposit
                    ? .deposit(pool: self.pool, amount: amount.description)
                    : .withdraw(pool: self.pool, amount: amount.description)
            )
        })
        present(alert, animated: true)
    }

    private func transact(_ mutation: DemeterMutation) {
        guard MultiChainFeaturePolicy.current.demeterMutationsEnabled else {
            presentMessage(
                title: "Actions paused",
                message: "Demeter actions are temporarily disabled by the remote safety switch."
            )
            return
        }
        guard let service = DemeterMutationService(wallet: wallet, chain: chain, capabilities: capabilities) else {
            presentMessage(
                title: "Cannot sign",
                message: "Add a signable SORA account. This wallet may be watch-only or use unsupported external signing."
            )
            return
        }
        Task {
            do {
                let fee = try await service.estimateFee(for: mutation)
                await MainActor.run { self.confirm(mutation, service: service, fee: fee.fee) }
            } catch {
                await MainActor.run {
                    self.presentMessage(title: "Action unavailable", message: error.localizedDescription)
                }
            }
        }
    }

    private func confirm(_ mutation: DemeterMutation, service: DemeterMutationService, fee: String) {
        let alert = UIAlertController(
            title: "Confirm on SORA",
            message: "Estimated network fee: \(DemeterFormatting.naturalString(fee, assetId: PolkamarktConstants.feeAssetId, chain: chain)) XOR",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Confirm", style: .default) { [weak self] _ in
            Task {
                do {
                    let hash = try await service.submit(mutation)
                    await MainActor.run {
                        self?.onMutation()
                        self?.presentMessage(title: "Submitted", message: "SORA extrinsic \(hash)")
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

    private func presentMessage(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
