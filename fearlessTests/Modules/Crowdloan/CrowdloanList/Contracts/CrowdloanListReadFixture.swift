import BigInt
import RobinHood
import SoraKeystore
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class CrowdloanListReadFixture {
    let first: ChainModel
    let second: ChainModel
    let wallet: fearless.MetaAccountModel
    let manager: CrowdloanListReadManager
    let factory: CrowdloanListReadFactory
    let registry: CrowdloanListReadRegistry
    let remote: CrowdloanListReadRemote
    let local: CrowdloanListReadLocal
    let balances: CrowdloanListReadBalances
    let json: CrowdloanListReadJson
    let output: CrowdloanListReadOutput
    let preferences: SoraKeystore.InMemorySettingsManager
    let settings: CrowdloanChainSettings
    let events: EventCenter
    let interactor: CrowdloanListInteractor
    let error = NSError(domain: "crowdloan-list-contract", code: 71)

    init(display: Bool = false, hasAccount: Bool = true) throws {
        let url = display ? try XCTUnwrap(URL(string: "https://example.invalid/crowdloans")) : nil
        let first = Self.chain(marker: "a", url: url)
        let second = Self.chain(marker: "b", url: url)
        let wallet = Self.wallet(second: second, hasAccount: hasAccount)
        let manager = CrowdloanListReadManager()
        let factory = CrowdloanListReadFactory()
        let registry = CrowdloanListReadRegistry()
        let remote = CrowdloanListReadRemote()
        let local = CrowdloanListReadLocal()
        let balances = CrowdloanListReadBalances()
        let json = CrowdloanListReadJson()
        let output = CrowdloanListReadOutput()
        let preferences = SoraKeystore.InMemorySettingsManager()
        let settings = CrowdloanChainSettings(
            storageFacade: UserDataStorageTestFacade(), settings: preferences, operationQueue: OperationQueue()
        )
        let events = EventCenter()
        let interactor = CrowdloanListInteractor(
            selectedMetaAccount: wallet, settings: settings, chainRegistry: registry,
            crowdloanOperationFactory: factory, crowdloanRemoteSubscriptionService: remote,
            crowdloanLocalSubscriptionFactory: local, accountInfoSubscriptionAdapter: balances,
            jsonDataProviderFactory: json, operationManager: manager, eventCenter: events
        )
        interactor.presenter = output
        self.first = first
        self.second = second
        self.wallet = wallet
        self.manager = manager
        self.factory = factory
        self.registry = registry
        self.remote = remote
        self.local = local
        self.balances = balances
        self.json = json
        self.output = output
        self.preferences = preferences
        self.settings = settings
        self.events = events
        self.interactor = interactor
    }

    /// This public selection path uses real CrowdloanChainSettings.performSave and in-memory preferences.
    /// It does not call the cold setup path that opens a chain repository.
    func activate(_ chain: ChainModel? = nil) async {
        interactor.saveSelected(chainModel: chain ?? first)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func block(_ number: BlockNumber? = 10, chain: ChainModel? = nil) async throws {
        let selected = chain ?? first
        let provider = try XCTUnwrap(local.blocks[selected.chainId])
        let item = number.map { StringScaleMapper(value: $0) }
        await provider.emit([.insert(newItem: DecodedBlockNumber(identifier: "block-" + selected.chainId, item: item))])
    }

    func run(
        _ test: XCTestCase,
        until kinds: Set<CrowdloanListReadOutput.Kind> = [.projects, .contributions, .leases]
    ) async {
        let done = XCTestExpectation(description: "crowdloan outputs: \(kinds)")
        done.expectedFulfillmentCount = kinds.count
        var remaining = kinds
        output.onEvent = { kind in
            if remaining.remove(kind) != nil {
                done.fulfill()
            }
        }
        manager.queue.isSuspended = false
        await test.fulfillment(of: [done], timeout: 5)
        output.onEvent = nil
        let drained = XCTestExpectation(description: "enqueued operation completion callbacks returned")
        manager.completions.notify(queue: .main) { drained.fulfill() }
        await test.fulfillment(of: [drained], timeout: 5)
        if manager.completions.wait(timeout: .now()) != .success {
            manager.queue.cancelAllOperations()
        } else {
            manager.queue.isSuspended = true
        }
    }

    func fund(_ paraId: ParaId, index: UInt32, useFundIndex: Bool = false) throws -> Crowdloan {
        let fields: [String: Any] = [
            "depositor": Data(repeating: 3, count: 32).base64EncodedString(), "deposit": "0",
            "raised": "25", "end": "200", "cap": "1000", "lastContribution": ["Never"],
            "firstPeriod": "1", "lastPeriod": "2", useFundIndex ? "fundIndex" : "trieIndex": String(index)
        ]
        return try Crowdloan(paraId: paraId, fundInfo: JSONDecoder().decode(
            CrowdloanFunds.self, from: JSONSerialization.data(withJSONObject: fields)
        ))
    }

    func contribution(_ amount: UInt32) throws -> CrowdloanContribution {
        try JSONDecoder().decode(CrowdloanContribution.self, from: Data("{\"balance\":\"\(amount)\",\"memo\":[]}".utf8))
    }

    func display(_ paraId: String, name: String) -> CrowdloanDisplayInfo {
        CrowdloanDisplayInfo(
            paraid: paraId, name: name, token: "DOT", description: name,
            website: "https://example.invalid", icon: "https://example.invalid/icon.png", rewardRate: nil,
            endingBlock: nil, disabled: nil, flow: nil
        )
    }

    private static func chain(marker: String, url: URL?) -> ChainModel {
        let asset = AssetModel(
            id: "0", name: "DOT", symbol: "DOT", precision: 10, icon: nil,
            currencyId: nil, existentialDeposit: nil, color: nil, isUtility: true, isNative: true,
            staking: nil, purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil,
            coingeckoPriceId: nil
        )
        return ChainModel(
            rank: nil, disabled: false, chainId: String(repeating: marker, count: 64), paraId: nil,
            name: marker, assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            externalApi: url.map { ChainModel.ExternalApiSet(crowdloans: .init(type: "github", url: $0)) },
            iosMinAppVersion: nil, identityChain: nil
        )
    }

    private static func wallet(second: ChainModel, hasAccount: Bool) -> fearless.MetaAccountModel {
        let account = hasAccount ? Data(repeating: 1, count: 32) : nil
        let chainAccount = SSFModels.ChainAccountModel(
            chainId: second.chainId, accountId: Data(repeating: 2, count: 32),
            publicKey: Data(repeating: 2, count: 32), cryptoType: 0, ethereumBased: false
        )
        return fearless.MetaAccountModel(
            metaId: "crowdloan-list", name: "Local fixture", substrateAccountId: account,
            substrateCryptoType: 0, substratePublicKey: account, ethereumAddress: nil, ethereumPublicKey: nil,
            chainAccounts: hasAccount ? [chainAccount] : [], assetKeysOrder: nil, canExportEthereumMnemonic: false,
            unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(), networkManagmentFilter: nil,
            assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
    }
}

func assertCrowdloanListFailure<T>(
    _ result: Result<T, Error>?, matching expected: Error, file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertThrowsError(try XCTUnwrap(result, file: file, line: line).get(), file: file, line: line) { error in
        XCTAssertEqual((error as NSError).domain, (expected as NSError).domain, file: file, line: line)
        XCTAssertEqual((error as NSError).code, (expected as NSError).code, file: file, line: line)
    }
}

final class CrowdloanListReadOutput: CrowdloanListInteractorOutputProtocol {
    enum Kind: Hashable { case projects, contributions, leases, display, blocks, blockTime, period, offset, chain,
                               balance
    }

    var projects: [Result<[Crowdloan], Error>] = []
    var contributions: [Result<CrowdloanContributionDict, Error>] = []
    var leases: [Result<ParachainLeaseInfoDict, Error>] = []
    var display: [Result<CrowdloanDisplayInfoDict, Error>] = []
    var blocks: [Result<BlockNumber?, Error>] = []
    var blockTimes: [Result<BlockTime, Error>] = []
    var periods: [Result<LeasingPeriod, Error>] = []
    var offsets: [Result<LeasingOffset, Error>] = []
    var chains: [Result<ChainModel, Error>] = []
    var balances: [Result<AccountInfo?, Error>] = []
    var deliveredOnMain = true
    var onEvent: ((Kind) -> Void)?
    private func emit(_ kind: Kind) {
        deliveredOnMain = deliveredOnMain && Thread.isMainThread
        onEvent?(kind)
    }

    func didReceiveCrowdloans(result: Result<[Crowdloan], Error>) {
        projects.append(result); emit(.projects)
    }

    func didReceiveContributions(result: Result<CrowdloanContributionDict, Error>) {
        contributions.append(result); emit(.contributions)
    }

    func didReceiveLeaseInfo(result: Result<ParachainLeaseInfoDict, Error>) {
        leases.append(result); emit(.leases)
    }

    func didReceiveDisplayInfo(result: Result<CrowdloanDisplayInfoDict, Error>) {
        display.append(result); emit(.display)
    }

    func didReceiveBlockNumber(result: Result<BlockNumber?, Error>) {
        blocks.append(result); emit(.blocks)
    }

    func didReceiveBlockDuration(result: Result<BlockTime, Error>) {
        blockTimes.append(result); emit(.blockTime)
    }

    func didReceiveLeasingPeriod(result: Result<LeasingPeriod, Error>) {
        periods.append(result); emit(.period)
    }

    func didReceiveLeasingOffset(result: Result<LeasingOffset, Error>) {
        offsets.append(result); emit(.offset)
    }

    func didReceiveSelectedChain(result: Result<ChainModel, Error>) {
        chains.append(result); emit(.chain)
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) {
        balances.append(result); emit(.balance)
    }
}
