import SoraFoundation
import SSFCloudStorage
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class BackupWalletContractFixture {
    let wallet: MetaAccountModel
    let interactor = BackupWalletContractInteractor()
    let router = BackupWalletContractRouter()
    let factory = BackupWalletContractFactory()
    let logger = AlchemyNftLogger()
    let presenter: BackupWalletPresenter
    var view: BackupWalletContractView?

    init(wallet: MetaAccountModel = AccountGenerator.generateMetaAccount()) throws {
        self.wallet = wallet
        presenter = try BackupWalletPresenter(
            wallet: wallet, interactor: interactor, router: router, logger: logger,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")),
            viewModelFactory: factory
        )
        view = BackupWalletContractView()
        presenter.didLoad(view: try XCTUnwrap(view))
    }

    func select(_ row: Int, section: Int = 1) {
        presenter.didSelectRowAt(IndexPath(row: row, section: section))
    }

    func receiveAccounts(_ addresses: [String]) {
        presenter.didReceiveBackupAccounts(result: .success(addresses.map { OpenBackupAccount(address: $0) }))
    }

    func drain(_ test: XCTestCase) {
        let delivered = test.expectation(description: "All previously queued view models delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        test.wait(for: [delivered], timeout: 2)
    }

    func balance(_ amount: Decimal) -> WalletBalanceInfo {
        WalletBalanceInfo(
            totalFiatValue: amount, enabledAssetFiatBalance: amount, dayChangePercent: 2,
            dayChangeValue: 1, totalDayChangePercent: 2, totalDayChangeValue: 1, currency: Currency.defaultCurrency(), prices: [], accountInfos: [:], exclusions: PortfolioExclusions()
        )
    }
}

final class BackupWalletContractView: UIViewController, BackupWalletViewInput {
    var controller: UIViewController { self }
    var models: [ProfileViewModelProtocol] = []
    var loadingStarts = 0
    var loadingStops = 0
    func didReceive(viewModel: ProfileViewModelProtocol) { models.append(viewModel) }
    func didStartLoading() { loadingStarts += 1 }
    func didStopLoading() { loadingStops += 1 }
}

final class BackupWalletContractInteractor: BackupWalletInteractorInput {
    weak var output: BackupWalletInteractorOutput?
    var setups = 0
    var refreshes = 0
    var removals = 0
    func setup(with output: BackupWalletInteractorOutput) { self.output = output
        setups += 1
    }

    func viewDidAppear() { refreshes += 1 }
    func removeBackupFromGoogle() { removals += 1 }
}

final class BackupWalletContractFactory: BackupWalletViewModelFactoryProtocol {
    struct Input {
        let wallet: MetaAccountModel
        let locale: Locale
        let balance: WalletBalanceInfo?
        let options: [ExportOption]
        let accounts: [OpenBackupAccount]?
    }

    var inputs: [Input] = []
    func createViewModel(
        from wallet: MetaAccountModel, locale: Locale, balance: WalletBalanceInfo?,
        exportOptions: [ExportOption], backupAccounts: [OpenBackupAccount]?
    ) -> ProfileViewModelProtocol {
        inputs.append(Input(
            wallet: wallet,
            locale: locale,
            balance: balance,
            options: exportOptions,
            accounts: backupAccounts
        ))
        return ProfileViewModel(
            profileUserViewModel: WalletsManagmentCellViewModel(
                isSelected: false, walletName: "render-\(inputs.count)", fiatBalance: nil,
                dayChange: nil, accountScoreViewModel: nil
            ),
            profileOptionViewModel: [],
            logoutViewModel: ProfileOptionViewModel(
                title: "Logout", icon: nil, accessoryTitle: nil, accessoryImage: nil,
                accessoryType: .arrow, option: nil
            )
        )
    }
}
