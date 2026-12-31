import BigInt
@testable import fearless
import Network
import RobinHood
import SSFModels
import TonSwift
import XCTest

/// The owner's TON index (ti.soramitsu.io) behind a stand-in on this machine, with tonapi.io behind another one.
final class TonIndexerBalancesTests: XCTestCase {
    private static let owner = TonBalanceModels.rawAccount
    private static let master = TonBalanceModels.tokenRoot
    private static let jettonWallet = TonBalanceModels.ownerWallet

    private var time = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - When the index is believed

    func testAServiceThatProvesItselfAnswers() async throws {
        let service = try TonIndexStandIn(test: self)
        let answer = await reader(service).amounts(of: try Self.address(Self.owner))
        let amounts = try XCTUnwrap(answer)
        XCTAssertEqual(amounts.toncoin, 1_500_000_000)
        XCTAssertEqual(amounts.jettons.map(\.amount), [25_000_000])
        XCTAssertEqual(amounts.jettons.map(\.master), [try Self.address(Self.master)])
        XCTAssertTrue(amounts.listsEveryJetton)
        XCTAssertEqual(service.paths, ["service-info", "health", "balance"])
    }

    func testAnythingLessIsLeftToTonAPI() async throws {
        let cases: [(name: String, route: String, reply: TonIndexStandIn.Reply)] = [
            ("the testnet service of today", "service-info", .status(404)),
            ("another service", "service-info", .json(Self.info(["serviceId": "si.soramitsu.io"]))),
            ("another chain", "service-info", .json(Self.info(["chainId": "ton:testnet"]))),
            ("a testnet that names the mainnet chain", "service-info", .json(Self.info(["network": "testnet"]))),
            ("another address", "service-info", .json(Self.info(["publicBaseUrl": "https://ti.example.org"]))),
            ("a newer contract", "service-info", .json(Self.info(["schemaVersion": 2]))),
            ("a service that also writes", "service-info", .json(Self.info(["readOnly": false]))),
            ("no account balances", "service-info", .json(Self.info(["capabilities": ["account-state"]]))),
            ("health without a network", "health", .json(["indexerLagSec": 3])),
            ("health of the testnet", "health", .json(["indexerLagSec": 3, "network": "testnet"])),
            ("health without a lag", "health", .json(["network": "mainnet"])),
            ("a minute and a second behind", "health", .json(["indexerLagSec": 61, "network": "mainnet"])),
            ("a clock in the future", "health", .json(["indexerLagSec": -31, "network": "mainnet"])),
            ("a failing health check", "health", .status(500)),
            ("a balance of the testnet", "balance", .json(Self.balance(["network": "testnet"]))),
            ("an unconfirmed balance", "balance", .json(Self.balance(["confirmed": false]))),
            ("a balance that is no number", "balance", .json(Self.balance(["ton": ["balance": "1.5"]]))),
            ("a negative balance", "balance", .json(Self.balance(["ton": ["balance": "-1"]]))),
            ("an empty balance", "balance", .json(Self.balance(["ton": ["balance": ""]]))),
            ("a jetton listed twice", "balance", .json(Self.balance(["jettons": [Self.jetton(), Self.jetton()]]))),
            ("a refused balance", "balance", .status(429)),
            ("an answer that is no JSON", "balance", .text("<html>")),
            ("a closed connection", "balance", .hangUp)
        ]
        for (name, route, reply) in cases {
            let service = try TonIndexStandIn(test: self)
            service.set(route, reply)
            let amounts = await reader(service).amounts(of: try Self.address(Self.owner))
            XCTAssertNil(amounts, name)
        }
    }

    func testAServiceThatIsNotThereIsLeftToTonAPI() async throws {
        let service = try TonIndexStandIn(test: self)
        let reader = reader(service)
        service.close()
        let amounts = await reader.amounts(of: try Self.address(Self.owner))
        XCTAssertNil(amounts)
    }

    func testAProofHoldsForAMinuteAndARefusalForTen() async throws {
        let service = try TonIndexStandIn(test: self), address = try Self.address(Self.owner)
        let reader = reader(service)
        for _ in 0 ..< 3 { _ = await reader.amounts(of: address) }
        XCTAssertEqual(service.paths, ["service-info", "health", "balance", "balance", "balance"])
        service.set("health", .json(["indexerLagSec": 90, "network": "mainnet"]))
        time += TonIndexerBalances.proofLifetime
        let late = await reader.amounts(of: address)
        XCTAssertNil(late, "The proof is renewed, and a service that fell behind is not believed")
        service.set("health", .json(["indexerLagSec": 2, "network": "mainnet"]))
        let asked = service.paths.count
        time += TonIndexerBalances.refusalPause - 1
        let early = await reader.amounts(of: address)
        XCTAssertNil(early)
        XCTAssertEqual(service.paths.count, asked, "A service that failed is left alone")
        time += 1
        let back = await reader.amounts(of: address)
        XCTAssertNotNil(back)
    }

    func testScreensThatAskTogetherShareOneProof() async throws {
        let service = try TonIndexStandIn(test: self), address = try Self.address(Self.owner)
        let reader = reader(service)
        let answers = await withTaskGroup(of: TonIndexedAmounts?.self) { group in
            for _ in 0 ..< 5 { group.addTask { await reader.amounts(of: address) } }
            return await group.reduce(into: [TonIndexedAmounts?]()) { $0.append($1) }
        }
        XCTAssertEqual(answers.compactMap { $0 }.count, 5)
        XCTAssertEqual(service.paths.filter { $0 == "service-info" }.count, 1)
    }

    /// `TI_CHECK_URL=http://127.0.0.1:8797` reads a real copy of the service; without it the test does nothing.
    func testARealCopyOfTheServiceIsBelieved() async throws {
        guard let base = ProcessInfo.processInfo.environment["TI_CHECK_URL"] else {
            throw XCTSkip("Set TI_CHECK_URL to a running mainnet copy of the service")
        }
        let reader = TonIndexerBalances(client: TonIndexerClient(defaultBaseURL: base))
        // A public address: the TON Foundation's old wallet.
        let address = try Self.address("0:83dfd552e63729b472fcbcc8c45ebcc6691702558b68ec7527e1ba403a0f31a8")
        let amounts = await reader.amounts(of: address)
        XCTAssertGreaterThan(try XCTUnwrap(amounts).toncoin, 0)
    }

    // MARK: - What the wallet shows

    func testTheCoinComesFromTheIndexAndTheJettonsFromTonAPI() async throws {
        let wallet = try TonIndexedWallet(index: indexed(toncoin: 7, jettons: []))
        let shown = try await wallet.all()
        XCTAssertEqual(shown.coin, 7)
        XCTAssertEqual(shown.jetton, 40, "tonapi.io describes and prices jettons, so its list is used while it answers")
        XCTAssertFalse(wallet.tonAPI.paths.contains("account"))
    }

    func testWithoutTheIndexEverythingComesFromTonAPI() async throws {
        let wallet = try TonIndexedWallet(index: nil)
        let shown = try await wallet.all()
        XCTAssertEqual(shown.coin, 123)
        XCTAssertEqual(shown.jetton, 40)
    }

    func testTheIndexCarriesTheWalletWhileTonAPIIsDown() async throws {
        let wallet = try TonIndexedWallet(index: indexed(toncoin: 7, jettons: [(Self.master, Self.jettonWallet, 9)]))
        wallet.tonAPI.isDown = true
        let shown = try await wallet.all()
        XCTAssertEqual(shown.coin, 7)
        XCTAssertEqual(shown.jetton, 9)
        let single = try await wallet.jetton()
        XCTAssertEqual(single, 9)
    }

    func testAWholeListWithoutAKnownJettonMeansNone() async throws {
        let wallet = try TonIndexedWallet(index: indexed(toncoin: 7, jettons: []))
        wallet.tonAPI.isDown = true
        let single = try await wallet.jetton()
        XCTAssertEqual(single, 0)
    }

    func testAnIncompleteListNeverMakesAZero() async throws {
        let wallet = try TonIndexedWallet(index: indexed(toncoin: 7, jettons: [], isWhole: false))
        wallet.tonAPI.isDown = true
        await assertThrows { _ = try await wallet.jetton() }
        do {
            _ = try await wallet.all()
            XCTFail("The jettons were not read")
        } catch let error as IncompleteAccountInfosError {
            let ids = try wallet.ids()
            XCTAssertEqual(error.accountInfos[ids.coin]??.data.free, 7, "The index's coin is kept")
            XCTAssertEqual(error.unreadChainAssetIds, [ids.jetton])
        }
        let coin = try await wallet.coin()
        XCTAssertEqual(coin, 7)
    }

    func testARefusedJettonListIsAskedAgainBeforeTheIndexStandsIn() async throws {
        let wallet = try TonIndexedWallet(index: indexed(toncoin: 7, jettons: [(Self.master, Self.jettonWallet, 9)]))
        wallet.tonAPI.refusals = 2
        let patient = try await wallet.jetton()
        XCTAssertEqual(patient, 40, "tonapi.io answered the third time")
        XCTAssertEqual(wallet.tonAPI.paths, ["jettons", "jettons", "jettons"])
        wallet.tonAPI.refusals = 3
        let replaced = try await wallet.jetton()
        XCTAssertEqual(replaced, 9)
        XCTAssertEqual(wallet.tonAPI.paths.count, 6)
    }

    func testBothServicesDownIsAFailureAndNotAZero() async throws {
        let wallet = try TonIndexedWallet(index: nil)
        wallet.tonAPI.isDown = true
        await assertThrows { _ = try await wallet.coin() }
        await assertThrows { _ = try await wallet.jetton() }
        await assertThrows { _ = try await wallet.all() }
    }

    func testAJettonTheAppDoesNotKnowIsLeftOutWhileTonAPIIsDown() async throws {
        let wallet = try TonIndexedWallet(index: indexed(toncoin: 7, jettons: [
            (Self.master, Self.jettonWallet, 9), (TonBalanceModels.otherTokenRoot, TonBalanceModels.otherWallet, 5)
        ]))
        wallet.tonAPI.isDown = true
        let shown = try await wallet.all()
        XCTAssertEqual(shown.jetton, 9)
        XCTAssertEqual(shown.count, 2, "Without its name and decimals an unknown jetton cannot be shown")
    }

    func testANodeTheUserChoseAndTheTestnetNeverUseTheIndex() async throws {
        let index = indexed(toncoin: 7, jettons: [])
        for (host, chainId) in [("own-node.example.org", "-239"), ("testnet.tonapi.io", "-3")] {
            let wallet = try TonIndexedWallet(index: index, host: host, chainId: chainId)
            let coin = try await wallet.coin()
            XCTAssertEqual(coin, 123, host)
        }
        XCTAssertEqual(index.asked, 0)
    }

    // MARK: - Helpers

    private func reader(_ service: TonIndexStandIn) -> TonIndexerBalances {
        TonIndexerBalances(client: TonIndexerClient(defaultBaseURL: service.url), now: { [unowned self] in time })
    }

    private func indexed(
        toncoin: BigUInt, jettons: [(master: String, wallet: String, amount: BigUInt)], isWhole: Bool = true
    ) -> TonIndexStub {
        TonIndexStub(TonIndexedAmounts(
            toncoin: toncoin,
            jettons: jettons.compactMap { row in
                guard let master = try? Self.address(row.master), let wallet = try? Self.address(row.wallet) else { return nil }
                return .init(master: master, wallet: wallet, amount: row.amount, symbol: nil, decimals: nil)
            },
            listsEveryJetton: isWhole
        ))
    }

    private func assertThrows(_ work: () async throws -> Void, line: UInt = #line) async {
        do {
            try await work()
            XCTFail("A failed lookup must not look like an answer", line: line)
        } catch {}
    }

    private static func address(_ raw: String) throws -> TonSwift.Address { try TonSwift.Address.parse(raw: raw) }

    static func info(_ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "schemaVersion": 1, "serviceId": "ti.soramitsu.io", "serviceName": "TonSwap Indexer", "ecosystem": "ton",
            "chainId": "ton:mainnet", "network": "mainnet", "publicBaseUrl": "https://ti.soramitsu.io", "readOnly": true,
            "capabilities": ["account-balance", "account-balances", "account-state", "run-get-method", "account-jettons", "account-history"],
            "endpoints": ["balance": "/api/indexer/v1/accounts/{address}/balance"]
        ].merging(changes) { $1 }
    }

    static func jetton() -> [String: Any] {
        ["master": master, "wallet": jettonWallet, "balance": "25000000", "decimals": 6, "symbol": "USD₮"]
    }

    static func balance(_ changes: [String: Any] = [:]) -> [String: Any] {
        [
            "ton": ["balance": "1500000000", "last_tx_lt": "1"], "jettons": [jetton()], "jettons_complete": true,
            "confirmed": true, "updated_at": 1_800_000_000, "network": "mainnet"
        ].merging(changes) { $1 }
    }
}

private final class TonIndexStub: TonIndexerBalanceReading {
    private let lock = NSLock()
    private let answer: TonIndexedAmounts
    private var count = 0
    var asked: Int { lock.withLock { count } }

    init(_ answer: TonIndexedAmounts) { self.answer = answer }

    func amounts(of _: TonSwift.Address) async -> TonIndexedAmounts? {
        lock.withLock { count += 1 }
        return answer
    }
}

/// A wallet with Toncoin and one known jetton, whose tonapi.io says 123 and 40.
private final class TonIndexedWallet {
    let tonAPI = TonAPIStandIn()
    private let subject: TonRemoteBalanceFetchingImpl
    private let chain: ChainModel
    private let wallet: MetaAccountModel
    private let operations = OperationManager()

    init(index: TonIndexerBalanceReading?, host: String = "tonapi.io", chainId: String = "-239") throws {
        chain = try TonBalanceModels.chain(
            assets: [TonBalanceModels.native(), TonBalanceModels.jetton()], id: chainId, host: host
        )
        wallet = TonBalanceModels.wallet(chainId: chainId)
        subject = TonRemoteBalanceFetchingImpl(
            chainRegistry: TonBalanceRegistry(),
            repositoryWrapper: BalanceRepositoryCacheWrapper(
                logger: EraPagingLogger(), repository: AnyDataProviderRepository(EthereumBalanceRepository()),
                operationManager: operations
            ),
            jettonInjector: TonBalanceInjector(), sessionConfiguration: tonAPI.configuration(),
            reads: TonBalanceReads(pauses: [0, 0]), indexer: index
        )
    }

    func coin() async throws -> BigUInt? { try await amount("TON") }
    func jetton() async throws -> BigUInt? { try await amount(TonBalanceModels.tokenRoot) }

    func all() async throws -> (coin: BigUInt?, jetton: BigUInt?, count: Int) {
        let infos = try await subject.fetchAccountInfos(for: chain, wallet: wallet)
        return (
            infos[try asset("TON").chainAssetId]??.data.free,
            infos[try asset(TonBalanceModels.tokenRoot).chainAssetId]??.data.free, infos.count
        )
    }

    func ids() throws -> (coin: ChainAssetId, jetton: ChainAssetId) {
        try (asset("TON").chainAssetId, asset(TonBalanceModels.tokenRoot).chainAssetId)
    }

    private func amount(_ id: String) async throws -> BigUInt? {
        try await subject.fetchAccountInfo(for: asset(id), wallet: wallet)?.data.free
    }

    private func asset(_ id: String) throws -> ChainAsset {
        ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first { $0.id == id }))
    }
}

/// tonapi.io inside the app's own URL session.
private final class TonAPIStandIn {
    private static let lock = NSLock()
    private static var services: [String: TonAPIStandIn] = [:]
    private static let header = "X-Ton-Index-Test"

    private let identifier = UUID().uuidString
    private var down = false
    private var refused = 0
    private var seen: [String] = []
    var isDown: Bool {
        get { Self.lock.withLock { down } }
        set { Self.lock.withLock { down = newValue } }
    }

    /// How many of the next requests are answered with "too many requests".
    var refusals: Int {
        get { Self.lock.withLock { refused } }
        set { Self.lock.withLock { refused = newValue } }
    }

    var paths: [String] { Self.lock.withLock { seen } }

    init() { Self.lock.withLock { Self.services[identifier] = self } }

    func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Loader.self]
        configuration.httpAdditionalHeaders = [Self.header: identifier]
        return configuration
    }

    private func reply(to url: URL) -> (Int, Any) {
        let parts = url.path.split(separator: "/")
        let route = parts.last == "rates" ? "rates" : parts.last == "jettons" ? "jettons" : "account"
        return Self.lock.withLock {
            seen.append(route)
            guard !down else { return (503, ["error": "down"]) }
            if refused > 0 {
                refused -= 1
                return (429, ["error": "too many requests"])
            }
            switch route {
            case "rates": return (200, ["rates": ["TON": TonBalanceModels.rates()]])
            case "jettons":
                var jetton = TonBalanceModels.jettonJSON()
                jetton["balance"] = "40"
                return (200, ["balances": [jetton]])
            default:
                var account = TonBalanceModels.accountJSON()
                account["balance"] = 123
                return (200, account)
            }
        }
    }

    private final class Loader: URLProtocol {
        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let service = TonAPIStandIn.lock.withLock {
                TonAPIStandIn.services[request.value(forHTTPHeaderField: TonAPIStandIn.header) ?? ""]
            }
            guard let url = request.url, let service else {
                client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                return
            }
            let (status, json) = service.reply(to: url)
            guard let data = try? JSONSerialization.data(withJSONObject: json),
                  let response = HTTPURLResponse(
                      url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]
                  )
            else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

/// ti.soramitsu.io on this machine: a real HTTP server that says what the mainnet service will say.
private final class TonIndexStandIn {
    enum Reply {
        case json([String: Any])
        case text(String)
        case status(Int)
        case hangUp
    }

    let url: String
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.fearless.ton.index")
    private var replies: [String: Reply]
    private var seen: [String] = []

    init(test: XCTestCase) throws {
        replies = [
            "service-info": .json(TonIndexerBalancesTests.info()),
            "health": .json(["lastMasterSeqno": 1, "indexerLagSec": 3, "network": "mainnet"]),
            "balance": .json(TonIndexerBalancesTests.balance())
        ]
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        let link = Link()
        listener.newConnectionHandler = { link.owner?.serve($0) }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success)
        url = "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)"
        link.owner = self
        test.addTeardownBlock { [listener] in listener.cancel() }
    }

    private final class Link { weak var owner: TonIndexStandIn? }

    var paths: [String] { queue.sync { seen } }
    func set(_ route: String, _ reply: Reply) { queue.sync { replies[route] = reply } }
    func close() { queue.sync { listener.cancel() } }

    private func serve(_ peer: NWConnection) {
        peer.start(queue: queue)
        read(peer, Data())
    }

    private func read(_ peer: NWConnection, _ earlier: Data) {
        peer.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, isComplete, error in
            let request = earlier + (data ?? Data())
            guard request.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if error == nil, !isComplete { read(peer, request) } else { peer.cancel() }
                return
            }
            let path = String(decoding: request, as: UTF8.self).split(separator: " ").dropFirst().first ?? ""
            let route = path.split(separator: "/").last.map(String.init) ?? ""
            seen.append(route)
            answer(peer, replies[route] ?? .status(404))
        }
    }

    private func answer(_ peer: NWConnection, _ reply: Reply) {
        var status = 200, body = Data()
        switch reply {
        case let .json(json): body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        case let .text(text): body = Data(text.utf8)
        case let .status(code): status = code
        case .hangUp:
            peer.forceCancel()
            return
        }
        let head = "HTTP/1.1 \(status) Test\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        peer.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in peer.cancel() })
    }
}
