import BigInt
import SoraFoundation
import SSFModels
import XCTest
@testable import fearless

struct RelayBalanceFixture {
    let state: StakingBalanceRelaychainViewModelState
    let factory: StakingBalanceRelaychainViewModelFactory
    let timer = RelayBalanceTimer()
    let listener = RelayBalanceListener()

    init() {
        let asset = ChainModelGenerator.generateAssetWithId("dot", symbol: "DOT", assetPresicion: 2)
        state = StakingBalanceRelaychainViewModelState(
            countdownTimer: timer,
            dataValidatingFactory: StakingDataValidatingFactory(presentable: RelayBalanceErrorPresenter())
        )
        state.setStateListener(listener)
        factory = StakingBalanceRelaychainViewModelFactory(
            asset: asset,
            balanceViewModelFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.displayInfo,
                selectedMetaAccount: AccountGenerator
                    .generateMetaAccount()
            ),
            timeFormatter: TotalTimeFormatter()
        )
    }

    func load(active: UInt64, unlocking: [(UInt64, UInt32)]) throws {
        let fields: [String: Any] = ["stash": Data(repeating: 1, count: 32).base64EncodedString(),
                                     "total": String(active + unlocking.reduce(0) { $0 + $1.0 }),
                                     "active": String(active),
                                     "unlocking": unlocking
                                         .map { ["value": String($0.0), "era": String($0.1)] },
                                     "claimedRewards": []]
        let ledger = try JSONDecoder().decode(
            StakingLedger.self,
            from: JSONSerialization.data(withJSONObject: fields)
        )
        state.didReceive(ledgerResult: .success(ledger))
        state.didReceive(activeEraResult: .success(3))
        state.didReceive(eraCountdownResult: .success(EraCountdown(
            activeEra: 3,
            currentEra: 3,
            eraLength: 6,
            sessionLength: 10,
            activeEraStartSessionIndex: 18,
            currentSessionIndex: 20,
            currentSlot: 205,
            genesisSlot: 0,
            blockCreationTime: 6000,
            createdAtDate: Date()
        )))
    }

    func model(price: PriceData? = nil) throws -> StakingBalanceViewModel {
        try XCTUnwrap(factory.buildViewModel(viewModelState: state, priceData: price))
            .value(for: Locale(identifier: "en"))
    }
}

final class RelayBalanceErrorPresenter: StakingErrorPresentable, SheetAlertPresentable, ErrorPresentable {}

final class RelayBalanceTimer: CountdownTimerProtocol {
    weak var delegate: CountdownTimerDelegate?
    var state: CountdownTimerState = .stopped
    let notificationInterval: TimeInterval = 1
    var remainedInterval: TimeInterval = 0
    var stops = 0

    func start(with interval: TimeInterval, runLoop _: RunLoop, mode _: RunLoop.Mode) {
        state = .inProgress
        remainedInterval = interval
        delegate?.didStart(with: interval)
    }

    func stop() {
        stops += 1
        let wasRunning: Bool
        if case .stopped = state {
            wasRunning = false
        } else {
            wasRunning = true
        }
        state = .stopped
        if wasRunning {
            delegate?.didStop(with: remainedInterval)
        }
        remainedInterval = 0
    }
}

final class RelayBalanceListener: StakingBalanceModelStateListener {
    var changes = 0
    var finishes = 0
    var routes: [String] = []
    func modelStateDidChanged(viewModelState _: StakingBalanceViewModelState) {
        changes += 1
    }

    func finishFlow() {
        finishes += 1
    }

    func decideShowSetupRebondFlow() {
        routes.append("custom")
    }

    func decideShowConfirmRebondFlow(flow: StakingRebondConfirmationFlow) {
        guard case let .relaychain(variant) = flow else { return }
        switch variant {
        case .all: routes.append("all")
        case .last: routes.append("last")
        default: routes.append("unexpected")
        }
    }
}
