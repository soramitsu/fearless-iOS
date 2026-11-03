import BigInt
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupFixture {
    let wallet = fearless.MetaAccountModel(
        metaId: "crowdloan-setup-wallet", name: "Wallet", substrateAccountId: Data(repeating: 1, count: 32),
        substrateCryptoType: 0, substratePublicKey: Data(repeating: 1, count: 32),
        ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
        canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
        networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: []
    )
    let asset = SendPresenterFixture.chainAsset(chainId: "crowdloan-setup", symbol: "DOT", precision: 2)
    let view = CrowdloanSetupView()
    let input = CrowdloanSetupInput()
    let router = CrowdloanSetupRouter()
    let errors = CrowdloanConfirmRouterProbe()
    let dates = CrowdloanSetupDates()
    let logger = HistoryInteractorLogger()
    let validator: CrowdloanConfirmValidatorProbe
    let models: CrowdloanContributionViewModelFactory
    let presenter: CrowdloanContributionSetupPresenter
    let locale: LocalizationManager
    let failure = NSError(domain: "crowdloan-setup-contract", code: 91)

    init() throws {
        let info = asset.asset.displayInfo(with: asset.chain.icon)
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        validator = CrowdloanConfirmValidatorProbe(router: errors, assetInfo: info)
        models = CrowdloanContributionViewModelFactory(
            assetInfo: info, chainDateCalculator: dates, iconGenerator: UniversalIconGenerator()
        )
        presenter = CrowdloanContributionSetupPresenter(
            interactor: input, wireframe: router,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: info,
                selectedMetaAccount: wallet
            ),
            contributionViewModelFactory: models, dataValidatingFactory: validator, assetInfo: info,
            localizationManager: locale, logger: logger, chainAsset: asset,
            selectedCurrency: wallet.selectedCurrency
        )
        presenter.view = view
        validator.real.view = view
    }

    func ready(amount: Decimal = 10, balance: BigUInt = 10000, fee: BigUInt? = 100) throws {
        presenter.didReceiveMinimumBalance(result: .success(10))
        presenter.didReceiveMinimumContribution(result: .success(100))
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: balance)))
        presenter.didReceiveCrowdloan(result: .success(try fund()))
        presenter.didReceiveBlockNumber(result: .success(100))
        presenter.didReceiveBlockDuration(result: .success(6000))
        presenter.didReceiveLeasingPeriod(result: .success(100))
        presenter.didReceiveLeasingOffset(result: .success(0))
        presenter.updateAmount(amount)
        if let fee { presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: fee))) }
    }

    func fund(
        paraId: ParaId = 2000,
        raised: UInt64 = 100,
        cap: UInt64 = 100_000,
        privateFund: Bool = false
    ) throws -> Crowdloan {
        let fields: [String: Any] = [
            "depositor": Data(repeating: 1, count: 32).base64EncodedString(),
            "deposit": "0", "raised": String(raised), "end": "200", "cap": String(cap),
            "lastContribution": ["Never"], "firstPeriod": "2", "lastPeriod": "3", "trieIndex": "1"
        ]
        var fund = try JSONDecoder()
            .decode(CrowdloanFunds.self, from: JSONSerialization.data(withJSONObject: fields))
        if privateFund { fund.verifier = .sr25519(Data(repeating: 2, count: 32)) }
        return Crowdloan(paraId: paraId, fundInfo: fund)
    }

    func display(
        paraId: String = "2000",
        rate: Decimal? = 2,
        flow: CustomCrowdloanFlow? = .karura,
        disabled: Bool? = nil
    ) -> CrowdloanDisplayInfo {
        CrowdloanDisplayInfo(
            paraid: paraId, name: "Project", token: "PRJ", description: "Description",
            website: "https://example.invalid/project", icon: "https://example.invalid/icon.png",
            rewardRate: rate, endingBlock: nil, disabled: disabled, flow: flow
        )
    }
}

final class CrowdloanSetupDates: ChainDateCalculatorProtocol {
    var interval: LeasingTimeInterval? = LeasingTimeInterval(
        duration: 172_800,
        tillDate: Date(timeIntervalSince1970: 1_700_000_000)
    )
    var periods: [LeasingPeriod] = []
    func intervalTillPeriod(
        _ period: LeasingPeriod,
        metadata _: CrowdloanMetadata,
        calendar _: Calendar
    ) -> LeasingTimeInterval? {
        periods.append(period)
        return interval
    }

    func differenceBetweenLeasingSlots(
        firstPeriod _: LeasingPeriod,
        lastPeriod _: LeasingPeriod,
        metadata _: CrowdloanMetadata,
        calendar _: Calendar
    ) -> LeasingTimeInterval? { interval }
}
