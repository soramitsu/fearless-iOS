import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class SolanaHistoryOperationFactoryTests: XCTestCase {
    func testAssemblyRoutesSolanaRegistryChainsToSolanaHistoryFactory() {
        let txStorage: CoreDataRepository<TransactionHistoryItem, CDTransactionHistoryItem> =
            SubstrateDataStorageFacade.shared.createRepository()
        let repository = AnyDataProviderRepository(txStorage)

        let mainnetFactory = HistoryOperationFactoriesAssembly.createOperationFactory(
            chain: Self.solanaChain(),
            txStorage: repository
        )
        let devnetFactory = HistoryOperationFactoriesAssembly.createOperationFactory(
            chain: Self.solanaChain(chainId: UniversalWalletRegistry.solanaDevnet.chainId),
            txStorage: repository
        )
        let registryMainnetFactory = HistoryOperationFactoriesAssembly.createOperationFactory(
            chain: Self.solanaChain(chainId: UniversalWalletRegistry.solanaMainnet.id),
            txStorage: repository
        )
        let registryDevnetFactory = HistoryOperationFactoriesAssembly.createOperationFactory(
            chain: Self.solanaChain(chainId: UniversalWalletRegistry.solanaDevnet.id),
            txStorage: repository
        )

        XCTAssertTrue(mainnetFactory is SolanaHistoryOperationFactory)
        XCTAssertTrue(registryMainnetFactory is SolanaHistoryOperationFactory)
        XCTAssertTrue(devnetFactory is SolanaHistoryOperationFactory)
        XCTAssertTrue(registryDevnetFactory is SolanaHistoryOperationFactory)
    }

    func testMapsNativeSolHistoryIntoWalletTransactionPage() throws {
        let client = FakeSolanaIndexerClient(
            response: Self.transactionsResponse(
                [
                    Self.transaction(signature: Self.signature1, nativeDelta: "-1005000"),
                    Self.transaction(signature: Self.signature2, nativeDelta: "750000", feeLamports: "0")
                ],
                nextBefore: Self.signature2
            )
        )

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        let page = try XCTUnwrap(result)
        XCTAssertEqual(client.verifiedBaseURLs, ["https://si.soramitsu.io"])
        XCTAssertEqual(client.lastWallet, Self.wallet)
        XCTAssertEqual(client.lastBefore, nil)
        XCTAssertEqual(client.lastLimit, 10)
        XCTAssertEqual(page.context?[SolanaHistoryOperationFactory.paginationCursorKey], Self.signature2)
        XCTAssertEqual(page.transactions.count, 2)

        let outgoing = page.transactions[0]
        XCTAssertEqual(outgoing.transactionId, Self.signature1)
        XCTAssertEqual(outgoing.status, .commited)
        XCTAssertEqual(outgoing.assetId, "SOL")
        XCTAssertEqual(outgoing.amount.decimalValue, Decimal(string: "0.001005"))
        XCTAssertEqual(outgoing.fees.first?.amount.decimalValue, Decimal(string: "0.000005"))
        XCTAssertEqual(outgoing.timestamp, 1_710_000_000)
        XCTAssertEqual(outgoing.type, TransactionType.outgoing.rawValue)

        let incoming = page.transactions[1]
        XCTAssertEqual(incoming.transactionId, Self.signature2)
        XCTAssertEqual(incoming.amount.decimalValue, Decimal(string: "0.00075"))
        XCTAssertTrue(incoming.fees.isEmpty)
        XCTAssertEqual(incoming.type, TransactionType.incoming.rawValue)
    }

    func testMapsTokenHistoryIntoWalletTransactionPage() throws {
        let client = FakeSolanaIndexerClient(
            response: Self.transactionsResponse(
                [
                    Self.transaction(
                        signature: Self.signature1,
                        nativeDelta: nil,
                        feeLamports: "5000",
                        tokenBalanceChanges: [
                            Self.tokenChange(mint: Self.usdcMint, amountDelta: "-1500")
                        ]
                    ),
                    Self.transaction(
                        signature: Self.signature2,
                        nativeDelta: nil,
                        tokenBalanceChanges: [
                            Self.tokenChange(mint: Self.otherTokenMint, amountDelta: "999")
                        ]
                    )
                ]
            )
        )

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.usdcAsset,
                chain: Self.solanaChain(),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        let page = try XCTUnwrap(result)
        XCTAssertEqual(client.verifiedBaseURLs, ["https://si.soramitsu.io"])
        XCTAssertEqual(client.transactionCalls, 1)
        XCTAssertEqual(page.transactions.count, 1)

        let outgoing = page.transactions[0]
        XCTAssertEqual(outgoing.transactionId, Self.signature1)
        XCTAssertEqual(outgoing.status, .commited)
        XCTAssertEqual(outgoing.assetId, Self.usdcMint)
        XCTAssertEqual(outgoing.amount.decimalValue, Decimal(string: "0.0015"))
        XCTAssertTrue(outgoing.fees.isEmpty)
        XCTAssertEqual(outgoing.type, TransactionType.outgoing.rawValue)
    }

    func testUsesPaginationCursorAndCustomBaseURL() throws {
        let client = FakeSolanaIndexerClient(
            response: Self.transactionsResponse([Self.transaction(signature: Self.signature2)])
        )

        _ = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(historyBaseURL: "https://si.soramitsu.io/"),
                address: Self.wallet,
                filters: [],
                pagination: Pagination(
                    count: 25,
                    context: [SolanaHistoryOperationFactory.paginationCursorKey: Self.signature1]
                )
            )
        )

        XCTAssertEqual(client.lastBaseURL, "https://si.soramitsu.io")
        XCTAssertEqual(client.lastBefore, Self.signature1)
        XCTAssertEqual(client.lastLimit, 25)
    }

    func testRegistryIdMainnetUsesSolanaMainnetHistory() throws {
        let client = FakeSolanaIndexerClient(
            response: Self.transactionsResponse([Self.transaction(signature: Self.signature1)])
        )

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(chainId: UniversalWalletRegistry.solanaMainnet.id),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        XCTAssertEqual(client.verifiedBaseURLs, ["https://si.soramitsu.io"])
        XCTAssertEqual(client.transactionCalls, 1)
        XCTAssertEqual(result?.transactions.first?.transactionId, Self.signature1)
    }

    func testRegistryIdDevnetUsesSolanaDevnetHistory() throws {
        let client = FakeSolanaIndexerClient(
            response: Self.transactionsResponse([Self.transaction(signature: Self.signature1)])
        )

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(chainId: UniversalWalletRegistry.solanaDevnet.id),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        XCTAssertEqual(client.verifiedBaseURLs, ["https://si.soramitsu.io"])
        XCTAssertEqual(client.transactionCalls, 1)
        XCTAssertEqual(result?.transactions.first?.transactionId, Self.signature1)
        XCTAssertEqual(result?.transactions.first?.assetId, UniversalWalletRegistry.solanaDevnet.nativeAsset.id)
    }

    func testGuardPathsAvoidIndexerCalls() throws {
        let unsupportedAsset = AssetModel(
            id: "USDC",
            name: "USD Coin",
            symbol: "USDC",
            precision: 6,
            isUtility: false,
            isNative: false
        )

        for (asset, pagination, filterSet) in [
            (unsupportedAsset, Pagination(count: 10), [WalletTransactionHistoryFilter(type: .transfer, selected: true)]),
            (Self.solAsset, Pagination(count: 0), [WalletTransactionHistoryFilter(type: .transfer, selected: true)]),
            (Self.solAsset, Pagination(count: 10), [WalletTransactionHistoryFilter(type: .reward, selected: true)])
        ] {
            let client = FakeSolanaIndexerClient()
            let result = try execute(
                SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                    asset: asset,
                    chain: Self.solanaChain(),
                    address: Self.wallet,
                    filters: filterSet,
                    pagination: pagination
                )
            )

            XCTAssertEqual(client.transactionCalls, 0)
            XCTAssertEqual(result?.transactions, [])
            XCTAssertNil(result?.context)
        }
    }

    func testMalformedAddressReturnsEmptyPageBeforeNetworkCall() throws {
        let client = FakeSolanaIndexerClient()

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(),
                address: "../bad",
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        XCTAssertEqual(client.transactionCalls, 0)
        XCTAssertEqual(result?.transactions, [])
        XCTAssertNil(result?.context)
    }

    func testIndexerOutageReturnsEmptyPage() throws {
        let client = FakeSolanaIndexerClient(error: TestError.indexerUnavailable)

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        XCTAssertEqual(client.transactionCalls, 0)
        XCTAssertEqual(client.verifiedBaseURLs, ["https://si.soramitsu.io"])
        XCTAssertEqual(result?.transactions, [])
        XCTAssertNil(result?.context)
    }

    /// The live si.soramitsu.io answers 404 for /service-info and every account route; an
    /// indexer for another cluster names that cluster. Neither may put rows on the mainnet
    /// history screen, which then offers the explorer instead.
    func testIndexerThatIsMissingOrOnAnotherCluster_neverSuppliesMainnetRows() throws {
        let rows = #"{"wallet":"\#(Self.wallet)","before":null,"nextBefore":null,"limit":25,"total":1,"syncedAt":1710000000000,"transactions":[{"signature":"\#(Self.signature1)","slot":100,"timestamp":1710000000,"status":"success","feeLamports":"5000","nativeBalanceChangeLamports":"-1000","tokenBalanceChanges":[],"programIds":[],"solswapRoute":null}]}"#
        func serviceInfo(chainId: String) -> String {
            #"{"schemaVersion":1,"serviceId":"si.soramitsu.io","serviceName":"Solswap Indexer","ecosystem":"solana","chainId":"\#(chainId)","network":"x","publicBaseUrl":"https://si.soramitsu.io","readOnly":true,"capabilities":[],"endpoints":{}}"#
        }
        let cases: [(String, IndexerTransport.Reply)] = [
            ("404", .status(404)),
            ("testnet", .serviceInfo(serviceInfo(chainId: "solana:testnet"))),
            ("devnet", .serviceInfo(serviceInfo(chainId: UniversalWalletRegistry.solanaDevnet.chainId))),
            ("outage", .status(503))
        ]

        for (name, reply) in cases {
            let transport = IndexerTransport(serviceInfo: reply, transactions: rows)
            let result = try execute(
                SolanaHistoryOperationFactory(client: SolanaIndexerClient(transport: transport)).fetchTransactionHistoryOperation(
                    asset: Self.solAsset,
                    chain: Self.solanaChain(),
                    address: Self.wallet,
                    filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                    pagination: Pagination(count: 10)
                )
            )

            XCTAssertEqual(result?.transactions, [], name)
            XCTAssertNil(result?.context, name)
            XCTAssertEqual(transport.paths, ["/api/indexer/v1/service-info"], "\(name): account history is never asked for")
        }

        // The same rows from an indexer that proves it serves mainnet are shown.
        let mainnet = IndexerTransport(
            serviceInfo: .serviceInfo(serviceInfo(chainId: UniversalWalletRegistry.solanaMainnet.chainId)),
            transactions: rows
        )
        let shown = try execute(
            SolanaHistoryOperationFactory(client: SolanaIndexerClient(transport: mainnet)).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )
        XCTAssertEqual(shown?.transactions.map(\.transactionId), [Self.signature1])
    }

    func testDropsSwapSelfAndUnknownDirectionRowsUntilWalletShapesExist() throws {
        let client = FakeSolanaIndexerClient(
            response: Self.transactionsResponse([
                Self.transaction(signature: Self.signature1, nativeDelta: "-1000", solswapRoute: "route"),
                Self.transaction(signature: Self.signature2, nativeDelta: "0")
            ])
        )

        let result = try execute(
            SolanaHistoryOperationFactory(client: client).fetchTransactionHistoryOperation(
                asset: Self.solAsset,
                chain: Self.solanaChain(),
                address: Self.wallet,
                filters: [WalletTransactionHistoryFilter(type: .transfer, selected: true)],
                pagination: Pagination(count: 10)
            )
        )

        XCTAssertEqual(result?.transactions, [])
    }

    func testFinalizedRpcHistoryPaginatesAndKeepsNativeFeeSeparate() throws {
        let transport = HistoryTransport()
        let factory = SolanaHistoryOperationFactory(transport: transport)
        let first = try XCTUnwrap(execute(factory.fetchTransactionHistoryOperation(
            asset: Self.solAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [], pagination: Pagination(count: 1)
        )))
        let sent = try XCTUnwrap(first.transactions.first)
        XCTAssertEqual(sent.transactionId, Self.signature1)
        XCTAssertEqual(sent.type, TransactionType.outgoing.rawValue)
        XCTAssertEqual(sent.amount.decimalValue, Decimal(string: "0.001"))
        XCTAssertEqual(sent.fees.first?.amount.decimalValue, Decimal(string: "0.000005"))
        XCTAssertEqual(first.context?["before"], Self.signature1)
        let second = try XCTUnwrap(execute(factory.fetchTransactionHistoryOperation(
            asset: Self.solAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [],
            pagination: Pagination(count: 1, context: first.context)
        )))
        let received = try XCTUnwrap(second.transactions.first)
        XCTAssertEqual(received.transactionId, Self.signature2)
        XCTAssertEqual(received.type, TransactionType.incoming.rawValue)
        XCTAssertTrue(received.fees.isEmpty)
        XCTAssertNil(second.context)
        XCTAssertEqual(transport.verifiedReads, transport.payloadReads)
        XCTAssertEqual(transport.payloadReads, 4)
        XCTAssertFalse(SolanaTransferTransactionBuilder.isTransactionSignature(String(repeating: "z", count: 88)))
    }

    func testRpcFindsTokenCreditWithoutWalletInAccountKeysForBothPrograms() throws {
        for program in [SolanaTokenProgram.splToken, .token2022] {
            let transport = HistoryTransport()
            transport.program = program
            let factory = SolanaHistoryOperationFactory(transport: transport)
            let page = try XCTUnwrap(execute(factory.fetchTransactionHistoryOperation(
                asset: Self.usdcAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [], pagination: Pagination(count: 10)
            )))
            let credit = try XCTUnwrap(page.transactions.first)
            XCTAssertEqual(credit.transactionId, Self.signature2)
            XCTAssertEqual(credit.type, TransactionType.incoming.rawValue)
            XCTAssertEqual(credit.amount.decimalValue, Decimal(string: "1.25"))
            XCTAssertTrue(credit.fees.isEmpty)
            XCTAssertEqual(page.transactions.count, 1)
            XCTAssertNil(page.context)
            XCTAssertEqual(transport.verifiedReads, transport.payloadReads)
        }
    }

    func testRpcFailureDoesNotReplaceCachedHistoryWithAnEmptyResult() {
        for fault in ["genesis", "signature", "slot", "cursor", "bool", "prunedAll"] {
            let transport = HistoryTransport()
            transport.fault = fault
            transport.program = .token2022
            let request = SolanaHistoryOperationFactory(transport: transport).fetchTransactionHistoryOperation(
                asset: Self.usdcAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [],
                pagination: Pagination(count: 10, context: fault == "cursor" ? ["before": "../invalid"] : nil)
            )
            XCTAssertThrowsError(try execute(request), fault)
            if fault == "genesis" { XCTAssertEqual(transport.payloadReads, 0) }
        }
    }

    func testTokenCreditsRequireMatchingOwnersPrecisionAndBalanceDeltas() throws {
        for fault in ["owner", "precision", "snapshotPrecision", "mint", "inflated", "debit", "withheld"] {
            let transport = HistoryTransport()
            transport.fault = fault
            transport.program = .splToken
            let page = try execute(SolanaHistoryOperationFactory(transport: transport).fetchTransactionHistoryOperation(
                asset: Self.usdcAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [], pagination: Pagination(count: 10)
            ))
            XCTAssertEqual(page?.transactions, [], fault)
        }
    }

    func testOlderPaymentsSurvivePruningAndUnrelatedTransactions() throws {
        for fault in ["pruned", "swaps"] {
            let transport = HistoryTransport()
            transport.fault = fault
            let page = try execute(SolanaHistoryOperationFactory(transport: transport).fetchTransactionHistoryOperation(
                asset: Self.solAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [], pagination: Pagination(count: 10)
            ))
            XCTAssertEqual(page?.transactions.map(\.transactionId), [Self.signature2], fault)
            XCTAssertNil(page?.context)
        }
    }

    func testTokenHistoryIncludesLegacyAndNonAssociatedCreditsAndShowsNetToken2022Amount() throws {
        for fault in ["legacy", "nonAssociated", "withheld", "ownerIndexUnavailable"] {
            let transport = HistoryTransport()
            transport.fault = fault
            transport.program = fault == "withheld" ? .token2022 : .splToken
            let page = try XCTUnwrap(execute(SolanaHistoryOperationFactory(transport: transport).fetchTransactionHistoryOperation(
                asset: Self.usdcAsset, chain: Self.solanaChain(), address: Self.wallet, filters: [], pagination: Pagination(count: 10)
            )))
            XCTAssertEqual(page.transactions.map(\.transactionId), [Self.signature2], fault)
            XCTAssertEqual(page.transactions.first?.amount.decimalValue, Decimal(string: fault == "withheld" ? "1.24" : "1.25"), fault)
        }
    }

    private final class HistoryTransport: UniversalWalletHTTPTransport {
        private typealias Fixture = SolanaHistoryOperationFactoryTests
        var verifiedReads = 0
        var payloadReads = 0
        var program: SolanaTokenProgram?
        var fault = ""
        let secondary = "So11111111111111111111111111111111111111112"

        func perform(_ request: URLRequest) async throws -> Data {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            let params = try XCTUnwrap(body["params"] as? [Any])
            let method = try XCTUnwrap(body["method"] as? String)
            let result: Any
            if method == "getGenesisHash" {
                verifiedReads += 1
                result = fault == "genesis" ? UniversalWalletRegistry.solanaDevnet.genesisHash : UniversalWalletRegistry.solanaMainnet.genesisHash
            } else {
                payloadReads += 1
                let options = try XCTUnwrap(params.last as? [String: Any])
                XCTAssertEqual(options["commitment"] as? String, "finalized")
                let key = try XCTUnwrap(params.first as? String)
                switch method {
                case "getAccountInfo":
                    let info: [String: Any] = ["executable": false, "owner": try XCTUnwrap(program).programAddress, "lamports": 123]
                    result = ["context": ["slot": 10], "value": info] as [String: Any]
                case "getTokenAccountsByOwner":
                    if fault == "ownerIndexUnavailable" { throw TestError.unexpectedEndpoint }
                    let info: [String: Any] = [
                        "mint": Fixture.usdcMint, "owner": Fixture.wallet, "tokenAmount": ["amount": "1250000", "decimals": 6] as [String: Any]
                    ]
                    let parsed: [String: Any] = ["type": "account", "info": info]
                    let account: [String: Any] = ["owner": try XCTUnwrap(program).programAddress, "data": ["parsed": parsed]]
                    let extra: [String: Any] = ["pubkey": secondary, "account": account]
                    result = ["context": ["slot": 10], "value": fault == "nonAssociated" ? [extra] : []] as [String: Any]
                case "getSignaturesForAddress":
                    let first: [String: Any] = ["signature": Fixture.signature1, "slot": 10]
                    let second: [String: Any] = ["signature": Fixture.signature2, "slot": 9]
                    if let program {
                        if fault == "nonAssociated" {
                            result = key == secondary ? [second] : []
                        } else if key == Fixture.wallet {
                            result = []
                        } else {
                            XCTAssertEqual(key, try SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
                                walletAddress: Fixture.wallet, mintAddress: Fixture.usdcMint, tokenProgram: program
                            ))
                            result = [second]
                        }
                    } else if fault == "swaps" {
                        let swaps: [[String: Any]] = (1 ... 4).map {
                            ["signature": String(Fixture.signature1.dropLast()) + String($0), "slot": 10]
                        }
                        result = swaps + [second]
                    } else {
                        result = options["before"] as? String == Fixture.signature1 ? [second] : [first, second]
                    }
                case "getTransaction":
                    if fault == "prunedAll" || (fault == "pruned" && key == Fixture.signature1) {
                        result = NSNull()
                    } else {
                        result = try transaction(key)
                    }
                default:
                    throw TestError.unexpectedEndpoint
                }
            }
            return try JSONSerialization.data(withJSONObject: ["id": try XCTUnwrap(body["id"]), "jsonrpc": "2.0", "result": result])
        }

        func transaction(_ signature: String) throws -> [String: Any] {
            let incoming = signature == Fixture.signature2
            let peer = Fixture.otherTokenMint
            var meta: [String: Any] = ["fee": 5000, "err": NSNull()]
            let keys: [String]
            let instruction: [String: Any]
            if let program {
                let ata = fault == "nonAssociated" ? secondary : try SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
                    walletAddress: Fixture.wallet, mintAddress: Fixture.usdcMint, tokenProgram: program
                )
                let source = try SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
                    walletAddress: peer, mintAddress: Fixture.usdcMint, tokenProgram: program
                )
                keys = [peer, source, ata, Fixture.usdcMint]
                let info: [String: Any] = [
                    "source": source, "destination": ata, "authority": peer, "mint": Fixture.usdcMint,
                    "tokenAmount": ["amount": "1250000", "decimals": fault == "precision" ? 9 : 6] as [String: Any]
                ]
                let legacy: [String: Any] = ["source": source, "destination": ata, "authority": peer, "amount": "1250000"]
                let parsed: [String: Any] = [
                    "type": fault == "legacy" ? "transfer" : "transferChecked", "info": fault == "legacy" ? legacy : info
                ]
                instruction = ["programId": program.programAddress, "parsed": parsed]
                func snapshot(_ index: Int, _ owner: String, _ amount: String) -> [String: Any] {
                    [
                        "accountIndex": index, "owner": owner, "mint": fault == "mint" ? peer : Fixture.usdcMint,
                        "programId": program.programAddress,
                        "uiTokenAmount": ["amount": amount, "decimals": fault == "snapshotPrecision" ? 9 : 6] as [String: Any]
                    ]
                }
                let credit = fault == "withheld" ? "1240000" : fault == "inflated" ? "1250001" : "1250000"
                meta["preTokenBalances"] = [snapshot(1, peer, "2250000"), snapshot(2, Fixture.wallet, "0")]
                meta["postTokenBalances"] = [
                    snapshot(1, peer, fault == "debit" ? "1000001" : "1000000"),
                    snapshot(2, fault == "owner" ? peer : Fixture.wallet, credit)
                ]
                if fault == "bool" { meta["fee"] = true }
            } else {
                keys = incoming ? [peer, Fixture.wallet] : [Fixture.wallet, peer]
                let info: [String: Any] = ["source": keys[0], "destination": keys[1], "lamports": 1_000_000]
                instruction = ["programId": SolanaTransferTransactionBuilder.systemProgramAddress,
                               "parsed": ["type": fault == "swaps" && !incoming ? "other" : "transfer", "info": info] as [String: Any]]
            }
            let message: [String: Any] = ["accountKeys": keys.map { ["pubkey": $0] }, "instructions": [instruction]]
            let tx: [String: Any] = ["message": message, "signatures": [fault == "signature" ? Fixture.signature1 : signature]]
            return ["transaction": tx, "meta": meta, "slot": fault == "slot" ? 77 : incoming ? 9 : 10, "blockTime": 1_710_000_000]
        }
    }

    private func execute(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>
    ) throws -> AssetTransactionPageData? {
        OperationQueue().addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try wrapper.targetOperation.extractResultData(throwing: BaseOperationError.parentOperationCancelled)
    }

    private final class FakeSolanaIndexerClient: SolanaIndexerClientProtocol {
        private let response: SolanaWalletTransactionsResponse
        private let error: Error?

        private(set) var verifiedBaseURLs: [String] = []
        private(set) var verifiedExpectedChainIds: [String] = []
        private(set) var transactionCalls = 0
        private(set) var lastWallet: String?
        private(set) var lastBaseURL: String?
        private(set) var lastBefore: String?
        private(set) var lastLimit: Int?

        init(
            response: SolanaWalletTransactionsResponse = SolanaHistoryOperationFactoryTests.transactionsResponse([]),
            error: Error? = nil
        ) {
            self.response = response
            self.error = error
        }

        func serviceInfo(baseURL _: String?) async throws -> SolanaIndexerServiceInfo {
            throw TestError.unexpectedEndpoint
        }

        func verifyServiceInfo(baseURL: String?, expectedChainId: String) async throws -> SolanaIndexerServiceInfo {
            verifiedBaseURLs.append(baseURL ?? "")
            verifiedExpectedChainIds.append(expectedChainId)
            if let error {
                throw error
            }

            return SolanaIndexerServiceInfo(
                schemaVersion: 1,
                serviceId: "si.soramitsu.io",
                serviceName: "Solswap Indexer",
                ecosystem: "solana",
                chainId: expectedChainId,
                network: expectedChainId.replacingOccurrences(of: "solana:", with: ""),
                publicBaseUrl: "https://si.soramitsu.io",
                readOnly: true,
                capabilities: [],
                endpoints: [:]
            )
        }

        func balances(wallet _: String, baseURL _: String?) async throws -> SolanaWalletBalancesResponse {
            throw TestError.unexpectedEndpoint
        }

        func assets(wallet _: String, baseURL _: String?) async throws -> SolanaWalletAssetsResponse {
            throw TestError.unexpectedEndpoint
        }

        func state(wallet _: String, baseURL _: String?) async throws -> SolanaWalletStateResponse {
            throw TestError.unexpectedEndpoint
        }

        func transactions(
            wallet: String,
            baseURL: String?,
            before: String?,
            limit: Int
        ) async throws -> SolanaWalletTransactionsResponse {
            transactionCalls += 1
            lastWallet = wallet
            lastBaseURL = baseURL
            lastBefore = before
            lastLimit = limit
            return response
        }

        func tokenMetadata(mint _: String, baseURL _: String?) async throws -> SolanaTokenMetadata {
            throw TestError.unexpectedEndpoint
        }

        func tokenMetadataBatch(mints _: [String], baseURL _: String?) async throws -> SolanaTokenMetadataBatchResponse {
            throw TestError.unexpectedEndpoint
        }
    }

    /// The indexer's HTTP side: /service-info answers as scripted, the account history route
    /// answers `transactions`. Records the paths it was asked for.
    private final class IndexerTransport: UniversalWalletHTTPTransport {
        enum Reply {
            case status(Int)
            case serviceInfo(String)
        }

        private let serviceInfo: Reply
        private let transactions: String
        private(set) var paths: [String] = []

        init(serviceInfo: Reply, transactions: String) {
            self.serviceInfo = serviceInfo
            self.transactions = transactions
        }

        func perform(_ request: URLRequest) async throws -> Data {
            let path = request.url?.path ?? ""
            paths.append(path)
            guard path.hasSuffix("/service-info") else {
                return Data(transactions.utf8)
            }
            switch serviceInfo {
            case let .status(code):
                throw UniversalWalletHTTPTransportError.httpStatusCode(code, Data(#"{"error":"not found"}"#.utf8))
            case let .serviceInfo(body):
                return Data(body.utf8)
            }
        }
    }

    private enum TestError: Error {
        case indexerUnavailable
        case unexpectedEndpoint
    }

    private static let wallet = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    private static let signature1 = String(repeating: "2", count: 88)
    private static let signature2 = String(repeating: "3", count: 88)
    private static let usdcMint = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    private static let otherTokenMint = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkYur5nC8LqgxmVZ1"

    private static let solAsset = AssetModel(
        id: "SOL",
        name: "Solana",
        symbol: "SOL",
        precision: 9,
        isUtility: true,
        isNative: true
    )
    private static let usdcAsset = AssetModel(
        id: usdcMint,
        name: "USD Coin",
        symbol: "USDC",
        precision: 6,
        isUtility: false,
        isNative: false
    )

    private static func solanaChain(
        chainId: String = UniversalWalletRegistry.solanaMainnet.chainId,
        historyBaseURL: String? = nil
    ) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "https://api.mainnet-beta.solana.com")!,
            name: "Solana",
            apikey: nil
        )

        let externalApi = historyBaseURL.map {
            ChainModel.ExternalApiSet(
                staking: nil,
                history: ChainModel.BlockExplorer(
                    type: "subquery",
                    url: URL(string: $0)!
                ),
                explorers: nil
            )
        }

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: Self.isSolanaDevnet(chainId) ? "Solana Devnet" : "Solana",
            assets: [solAsset],
            xcm: nil,
            nodes: [node],
            addressPrefix: 0,
            icon: nil,
            options: Self.isSolanaDevnet(chainId) ? [.testnet] : nil,
            externalApi: externalApi,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private static func isSolanaDevnet(_ chainId: String) -> Bool {
        [
            UniversalWalletRegistry.solanaDevnet.chainId,
            UniversalWalletRegistry.solanaDevnet.id
        ].contains(chainId)
    }

    private static func transactionsResponse(
        _ transactions: [SolanaWalletTransactionRecord],
        nextBefore: String? = nil
    ) -> SolanaWalletTransactionsResponse {
        SolanaWalletTransactionsResponse(
            wallet: wallet,
            before: nil,
            nextBefore: nextBefore,
            limit: 25,
            total: transactions.count,
            syncedAt: 1_710_000_000_000,
            transactions: transactions
        )
    }

    private static func transaction(
        signature: String,
        status: String = "success",
        nativeDelta: String? = "-1000",
        feeLamports: String? = "5000",
        tokenBalanceChanges: [SolanaTokenBalanceChange] = [],
        solswapRoute: String? = nil
    ) -> SolanaWalletTransactionRecord {
        SolanaWalletTransactionRecord(
            signature: signature,
            slot: 100,
            timestamp: 1_710_000_000,
            status: status,
            feeLamports: feeLamports,
            nativeBalanceChangeLamports: nativeDelta,
            tokenBalanceChanges: tokenBalanceChanges,
            programIds: [],
            solswapRoute: solswapRoute
        )
    }

    private static func tokenChange(
        mint: String = usdcMint,
        amountDelta: String = "-1500",
        decimals: Int = 6
    ) -> SolanaTokenBalanceChange {
        SolanaTokenBalanceChange(
            mint: mint,
            preAmount: "2000",
            postAmount: "500",
            amountDelta: amountDelta,
            decimals: decimals,
            uiAmountDeltaString: "-0.0015"
        )
    }
}
