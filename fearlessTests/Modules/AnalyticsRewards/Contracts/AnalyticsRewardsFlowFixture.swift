import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

final class AnalyticsRewardsFlowFixture {
    enum Flow: CaseIterable { case relaychain, parachain }
    let flow: Flow
    let wallet = AccountGenerator.generateMetaAccount()
    let chainAsset: ChainAsset
    let calendar: Calendar
    let now = Date()
    let balanceFactory: BalanceViewModelFactory
    let state: AnalyticsRewardsViewModelState
    let factory: AnalyticsViewModelFactoryBase<SubqueryRewardItemData>
    let flowFactory: AnalyticsRewardsFlowViewModelFactoryProtocol
    let locale = Locale(identifier: "en_US")

    init(_ flow: Flow) {
        self.flow = flow
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        self.calendar = calendar
        let asset = ChainModelGenerator.generateAssetWithId("0", symbol: "TST", assetPresicion: 2)
        chainAsset = ChainAsset(chain: ChainModelGenerator.generate(count: 1)[0], asset: asset)
        let balance = BalanceViewModelFactory(targetAssetInfo: chainAsset.assetDisplayInfo, selectedMetaAccount: wallet)
        balanceFactory = balance
        switch flow {
        case .relaychain:
            state = AnalyticsRewardsRelaychainViewModelState()
            let concrete = AnalyticsRewardsRelaychainViewModelFactory(assetInfo: chainAsset.assetDisplayInfo, balanceViewModelFactory: balance, calendar: calendar)
            factory = concrete; flowFactory = concrete
        case .parachain:
            state = AnalyticsRewardsParachainViewModelState(chainAsset: chainAsset, wallet: wallet)
            let concrete = AnalyticsRewardsParachainViewModelFactory(assetInfo: chainAsset.assetDisplayInfo, balanceViewModelFactory: balance, calendar: calendar)
            factory = concrete; flowFactory = concrete
        }
    }

    func receive(_ items: [SubqueryRewardItemData]?) {
        if let relay = state as? AnalyticsRewardsRelaychainViewModelState {
            relay.didReceieveSubqueryData(items)
        }
        if let para = state as? AnalyticsRewardsParachainViewModelState {
            para.didReceieveSubqueryData(items)
        }
    }

    func receive(error: Error) {
        if let relay = state as? AnalyticsRewardsRelaychainViewModelState {
            relay.didReceiveError(error)
        }
        if let para = state as? AnalyticsRewardsParachainViewModelState {
            para.didReceiveError(error)
        }
    }

    func month(_ offset: Int) -> Date {
        let start = calendar.dateInterval(of: .month, for: now)!.start
        return calendar.date(byAdding: .month, value: offset, to: start)!.addingTimeInterval(43200)
    }

    func reward(_ id: String, date: Date? = nil, amount: BigUInt = 100, isReward: Bool = true) -> SubqueryRewardItemData {
        SubqueryRewardItemData(eventId: id, timestamp: Int64((date ?? now).timeIntervalSince1970), validatorAddress: "reviewed-validator", era: 1, stashAddress: "reviewed-stash", amount: amount, isReward: isReward)
    }

    func model(period: AnalyticsPeriod = .all, index: Int? = nil, locale: Locale? = nil) -> AnalyticsRewardsViewModel? {
        flowFactory.createViewModel(viewModelState: state, priceData: nil, period: period, selectedChartIndex: index, locale: locale ?? self.locale)
    }

    func amount(_ value: Decimal, locale: Locale? = nil) -> String {
        balanceFactory.amountFromValue(value, usageCase: .listCrypto).value(for: locale ?? self.locale)
    }
}

final class AnalyticsRewardsFlowOutput: AnalyticsRewardsModelStateListener {
    var renders = 0
    var errors: [Error] = []
    func provideRewardsViewModel() {
        renders += 1
    }

    func provideError(_ error: Error) {
        errors.append(error)
    }
}
