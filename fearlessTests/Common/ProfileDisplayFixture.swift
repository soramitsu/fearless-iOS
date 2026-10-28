import SoraFoundation
import SoraKeystore
import SSFModels
import SSFNetwork
import SSFUtils
import XCTest
@testable import fearless

final class ProfileDisplayFixture {
    let biometry = ProfileDisplayBiometry()
    let statistics = ProfileDisplayStatistics()
    let settings = InMemorySettingsManager()
    var wallet = AccountGenerator.generateMetaAccount()
    lazy var factory = ProfileViewModelFactory(
        iconGenerator: UniversalIconGenerator(), biometry: biometry,
        settings: settings, accountScoreFetcher: statistics
    )

    func model(
        currency: Currency = .defaultCurrency(),
        locale: Locale = Locale(identifier: "en_US"),
        language: Language = Language(code: "en"),
        balance: WalletBalanceInfo? = nil,
        issues: [ChainIssue] = []
    ) -> ProfileViewModelProtocol {
        factory.createProfileViewModel(
            from: wallet, locale: locale, language: language,
            currency: currency, balance: balance, missingAccountIssue: issues
        )
    }

    func row(
        _ option: ProfileOption,
        in model: ProfileViewModelProtocol? = nil
    ) throws -> ProfileOptionViewModelProtocol {
        try XCTUnwrap((model ?? self.model()).profileOptionViewModel.first { $0.option == option })
    }

    func balance(
        currency: Currency = .defaultCurrency(),
        change: Decimal = 0.2,
        value: Decimal = 2
    ) -> WalletBalanceInfo {
        WalletBalanceInfo(
            totalFiatValue: 1234.5, enabledAssetFiatBalance: 1234.5,
            dayChangePercent: change, dayChangeValue: value, currency: currency,
            prices: [], accountInfos: [:]
        )
    }

    func switchValue(_ row: ProfileOptionViewModelProtocol) throws -> Bool {
        guard case let .switcher(value) = row.accessoryType else {
            XCTFail("Expected a settings switch"); throw NSError(domain: "ProfileDisplayFixture", code: 1)
        }
        return value
    }
}

final class ProfileDisplayBiometry: BiometryAuthProtocol {
    var availableBiometryType: AvailableBiometryType = .none
    var authenticationCalls = 0
    func authenticate(
        localizedReason _: String,
        completionQueue _: DispatchQueue,
        completionBlock: @escaping (Bool) -> Void
    ) {
        authenticationCalls += 1
        completionBlock(false)
    }
}

final class ProfileDisplayStatistics: AccountStatisticsFetching {
    var requests: [String] = []
    func subscribeForStatistics(address: String) async throws -> AsyncThrowingStream<AccountStatisticsResponse, Error> {
        requests.append(address)
        return AsyncThrowingStream { $0.finish() }
    }

    func fetchStatistics(address: String) async throws -> AccountStatisticsResponse? {
        requests.append(address)
        return nil
    }
}
