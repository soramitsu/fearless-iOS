import Foundation
import SoraFoundation

final class ExportSeedPresenter {
    weak var view: ExportGenericViewProtocol?
    var wireframe: ExportSeedWireframeProtocol!
    var interactor: ExportSeedInteractorInputProtocol!

    let flow: ExportFlow
    let localizationManager: LocalizationManager

    private var valueForBackup: [String]?
    /// Requested accounts whose raw seed is not shown. The wallet is never marked backed up
    /// while any is left, and the user is told which ones once the export warning is closed.
    private var notShown: [ExportSeedNotShown] = []
    private var isWarningOpen = false
    private var isLeaving = false
    private var notShownNoticePresented = false
    private var backupPending = false
    private var backupAttempt: UUID?
    private var backupRecorded = false

    init(flow: ExportFlow, localizationManager: LocalizationManager) {
        self.flow = flow
        self.localizationManager = localizationManager
    }

    func didTapStringExport(_ value: String?) {
        guard !isLeaving, !backupPending, let value = value else {
            return
        }

        let locale = localizationManager.selectedLocale

        let title = R.string.localizable.accountExportWarningTitle(preferredLanguages: locale.rLanguages)
        let message = R.string.localizable.accountExportWarningMessage(preferredLanguages: locale.rLanguages)

        let exportTitle = R.string.localizable.accountExportAction(preferredLanguages: locale.rLanguages)
        let exportAction = SheetAlertPresentableAction(title: exportTitle) { [weak self] in
            self?.share(value)
        }

        let cancelTitle = R.string.localizable.commonCancel(preferredLanguages: locale.rLanguages)
        let viewModel = SheetAlertPresentableViewModel(
            title: title,
            message: message,
            actions: [exportAction],
            closeAction: cancelTitle,
            icon: R.image.iconWarningBig()
        )

        wireframe.present(viewModel: viewModel, from: view)
    }

    func share(_ value: String) {
        guard !isLeaving, !backupPending else { return }
        wireframe.share(source: TextSharingSource(message: value), from: view) { [weak self] completed in
            if completed {
                self?.checkBackuped(for: value)
            }
        }
    }

    private func checkBackuped(for value: String) {
        valueForBackup?.removeAll(where: { $0 == value })
        guard !isLeaving, case .multiple = flow, valueForBackup?.isEmpty == true, notShown.isEmpty else {
            return
        }
        recordBackupStatus()
    }

    private func recordBackupStatus() {
        guard !isLeaving, !backupPending, !backupRecorded else { return }
        backupPending = true
        let attempt = UUID()
        backupAttempt = attempt
        interactor.didBackupSeed(wallet: flow.wallet) { [weak self] result in
            guard let self, self.backupAttempt == attempt else { return }
            self.backupAttempt = nil
            self.backupPending = false
            if case .success = result {
                self.backupRecorded = true
            }
            guard !self.isLeaving else { return }
            if case .failure = result {
                let locale = self.localizationManager.selectedLocale
                let retry = SheetAlertPresentableAction(
                    title: R.string.localizable.commonRetry(preferredLanguages: locale.rLanguages)
                ) { [weak self] in self?.recordBackupStatus() }
                self.wireframe.present(viewModel: SheetAlertPresentableViewModel(
                    title: R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale.rLanguages),
                    message: R.string.localizable.backupStatusSaveFailed(preferredLanguages: locale.rLanguages),
                    actions: [retry],
                    closeAction: R.string.localizable.commonCancel(preferredLanguages: locale.rLanguages)
                ), from: self.view)
            }
        }
    }

    private func presentNotShownIfNeeded() {
        guard !isWarningOpen, !isLeaving, !notShownNoticePresented, !notShown.isEmpty else {
            return
        }
        notShownNoticePresented = true

        let languages = localizationManager.selectedLocale.rLanguages
        let networks = notShown.map(\.chain.name).joined(separator: "\n")
        let jsonAction = SheetAlertPresentableAction(
            title: R.string.localizable.backupWalletJson(preferredLanguages: languages),
            style: .pinkBackgroundWhiteText
        ) { [weak self] in
            guard let self else {
                return
            }
            self.wireframe.showJsonExport(flow: self.flow, from: self.view)
        }
        let viewModel = SheetAlertPresentableViewModel(
            title: R.string.localizable.exportSeedUnavailableTitle(preferredLanguages: languages),
            message: R.string.localizable.exportSeedPartialMessage(networks, preferredLanguages: languages),
            actions: [jsonAction],
            closeAction: R.string.localizable.commonClose(preferredLanguages: languages),
            icon: R.image.iconWarningBig()
        )

        wireframe.present(viewModel: viewModel, from: view)
    }

    private func warningDidClose() {
        isWarningOpen = false
        presentNotShownIfNeeded()
    }
}

extension ExportSeedPresenter: ExportGenericPresenterProtocol {
    func didLeaveView() {
        isLeaving = true
    }

    func didLoadView() {
        guard !isLeaving else { return }
        let locale = localizationManager.selectedLocale

        let title = R.string.localizable.accountExportWarningTitle(preferredLanguages: locale.rLanguages)
        let message = R.string.localizable.accountExportWarningMessage(preferredLanguages: locale.rLanguages)

        let exportTitle = R.string.localizable.commonProceed(preferredLanguages: locale.rLanguages)
        let exportAction = SheetAlertPresentableAction(title: exportTitle, style: .pinkBackgroundWhiteText)

        let cancelTitle = R.string.localizable.commonCancel(preferredLanguages: locale.rLanguages)
        let cancelAction = SheetAlertPresentableAction(title: cancelTitle) { [weak self] in
            self?.isLeaving = true
            self?.wireframe.back(view: self?.view)
        }
        let viewModel = SheetAlertPresentableViewModel(
            title: title,
            message: message,
            actions: [exportAction, cancelAction],
            closeAction: nil,
            dismissCompletion: { [weak self] in
                self?.warningDidClose()
            },
            icon: R.image.iconWarningBig()
        )

        isWarningOpen = true
        wireframe.present(viewModel: viewModel, from: view)
    }

    func setup() {
        switch flow {
        case let .single(chain, address, wallet):
            interactor.fetchExportDataForAddress(address, chain: chain, wallet: wallet)
        case let .multiple(wallet, _):
            interactor.fetchExportDataForWallet(wallet, accounts: flow.exportingAccounts)
        }
    }
}

extension ExportSeedPresenter: ExportSeedInteractorOutputProtocol {
    func didReceive(exportData: [ExportSeedData], notShown: [ExportSeedNotShown]) {
        self.notShown = notShown

        let viewModels = exportData.compactMap { seedData in
            ExportStringViewModel(
                option: .seed,
                chain: seedData.chain,
                cryptoType: seedData.chain.isEthereumBased ? nil : seedData.cryptoType,
                derivationPath: seedData.derivationPath,
                data: seedData.seed.toHex(includePrefix: true),
                ethereumBased: seedData.chain.isEthereumBased
            )
        }

        valueForBackup = viewModels.map { $0.data }

        let multipleExportViewModel = MultiExportViewModel(
            viewModels: viewModels,
            option: .seed,
            flow: flow
        )

        view?.set(viewModel: multipleExportViewModel)
        presentNotShownIfNeeded()
    }

    func didReceive(error: Error) {
        if !wireframe.present(error: error, from: view, locale: localizationManager.selectedLocale) {
            _ = wireframe.present(
                error: CommonError.undefined,
                from: view,
                locale: localizationManager.selectedLocale
            )
        }
    }
}
