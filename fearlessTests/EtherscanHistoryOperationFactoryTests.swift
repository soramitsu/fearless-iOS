@testable import fearless
import Foundation
import SoraFoundation
import RobinHood
import SSFModels
import XCTest

final class EtherscanHistoryOperationFactoryTests: XCTestCase {
    func testReefRewardsPaginationAcceptsProgressAndRejectsRepeatedOrEmptyPages() async throws {
        let rewards = try await ReefStakingRewardsFetcher.collectPages { offset in
            ReefStakingPageReponse(result: [ReefRewardFixture(identifier: String(offset))], isLastPage: offset == 1)
        }
        XCTAssertEqual(rewards.map(\.identifier), ["0", "1"])

        for repeated in [false, true] {
            do {
                _ = try await ReefStakingRewardsFetcher.collectPages { _ in
                    ReefStakingPageReponse(result: repeated ? [ReefRewardFixture(identifier: "same")] : [], isLastPage: false)
                }
                XCTFail("A non-progressing rewards response must fail")
            } catch {
                XCTAssertTrue(error is ReefStakingPaginationError)
            }
        }
    }

    func testReefRewardsPaginationCapsUniquePages() async {
        var calls = 0
        do {
            _ = try await ReefStakingRewardsFetcher.collectPages(now: { 0 }) { offset in
                calls += 1
                return ReefStakingPageReponse(result: [ReefRewardFixture(identifier: String(offset))], isLastPage: false)
            }
            XCTFail("Unique cursors must not allow unbounded pagination")
        } catch {
            XCTAssertTrue(error is ReefStakingPaginationError)
        }
        XCTAssertEqual(calls, 1000)
    }

    func testReefRewardsPaginationRejectsOversizedPagesAndExpiredDeadline() async {
        do {
            _ = try await ReefStakingRewardsFetcher.collectPages { _ in
                ReefStakingPageReponse(
                    result: (0 ... 50).map { ReefRewardFixture(identifier: String($0)) },
                    isLastPage: true
                )
            }
            XCTFail("Oversized pages must fail")
        } catch {
            XCTAssertTrue(error is ReefStakingPaginationError)
        }

        var time: TimeInterval = 0
        var calls = 0
        do {
            _ = try await ReefStakingRewardsFetcher.collectPages(now: { time }) { offset in
                calls += 1
                time = 60
                return ReefStakingPageReponse(result: [ReefRewardFixture(identifier: String(offset))], isLastPage: false)
            }
            XCTFail("An expired deadline must stop pagination")
        } catch {
            XCTAssertTrue(error is ReefStakingPaginationError)
        }
        XCTAssertEqual(calls, 1)
    }

    func testGraphQLCursorRemainsOneBoundedStringLiteral() throws {
        let cursor = "cursor\"}) { injected } #\n\\\u{0}"
        let literal = try GraphQLQueryLiteral.string(cursor)
        XCTAssertEqual(try JSONDecoder().decode(String.self, from: Data(literal.utf8)), cursor)
        XCTAssertFalse(literal.contains("\n"))
        XCTAssertEqual(try GraphQLQueryLiteral.string(nil), "null")
        XCTAssertEqual(try GraphQLQueryLiteral.string("123"), "\"123\"")
        XCTAssertThrowsError(try GraphQLQueryLiteral.string(String(repeating: "a", count: 4097)))
        XCTAssertEqual(try GraphQLQueryLiteral.string(String(repeating: "a", count: 4096)).count, 4098)
    }

    func testOKLinkCredentialsRequireTheReviewedHTTPSOriginAndEndpoint() throws {
        try OklinkHistoryOperationFactory.validateEndpoint(XCTUnwrap(URL(string:
            "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=XLAYER"
        )))
        for rawURL in [
            "https://attacker.example/api/v5/explorer/address/transaction-list",
            "http://www.oklink.com/api/v5/explorer/address/transaction-list",
            "https://www.oklink.com.attacker.example/api/v5/explorer/address/transaction-list",
            "https://www.oklink.com:444/api/v5/explorer/address/transaction-list",
            "https://user@www.oklink.com/api/v5/explorer/address/transaction-list",
            "https://www.oklink.com/redirect"
        ] {
            XCTAssertThrowsError(try OklinkHistoryOperationFactory.validateEndpoint(XCTUnwrap(URL(string: rawURL))))
        }
    }

    func testBscMainnetUsesChainBoundV2AndUnifiedKey() throws {
        let url = try EtherscanHistoryOperationFactory.historyURL(
            address: "0x1234567890123456789012345678901234567890",
            baseURL: XCTUnwrap(URL(string: "https://api.bscscan.com/api")),
            chainId: "56",
            action: "tokentx",
            unifiedAPIKey: "unified-test-key"
        )

        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "api.etherscan.io")
        XCTAssertEqual(url.path, "/v2/api")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
        XCTAssertEqual(query["chainid"], "56")
        XCTAssertEqual(query["module"], "account")
        XCTAssertEqual(query["action"], "tokentx")
        XCTAssertEqual(query["apikey"], "unified-test-key")
    }

    func testV2RejectsWrongRegistryChainAndMissingUnifiedKey() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://api.bscscan.com/api"))
        XCTAssertThrowsError(try EtherscanHistoryOperationFactory.historyURL(
            address: "0x1234567890123456789012345678901234567890",
            baseURL: baseURL, chainId: "1", action: "txlist",
            unifiedAPIKey: "unified-test-key"
        )) { XCTAssertEqual($0 as? EtherscanHistoryError, .invalidEndpoint) }
        XCTAssertThrowsError(try EtherscanHistoryOperationFactory.historyURL(
            address: "0x1234567890123456789012345678901234567890",
            baseURL: baseURL, chainId: "56", action: "txlist",
            unifiedAPIKey: ""
        )) { XCTAssertEqual($0 as? EtherscanHistoryError, .missingAPIKey) }
    }

    func testIndependentEtherscanCompatibleExplorerKeepsItsEndpoint() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://explorer.oasys.games/api"))
        let url = try EtherscanHistoryOperationFactory.historyURL(
            address: "0x1234567890123456789012345678901234567890",
            baseURL: baseURL, chainId: "248", action: "txlist",
            unifiedAPIKey: "unified-test-key"
        )
        XCTAssertEqual(url.host, "explorer.oasys.games")
        XCTAssertEqual(url.path, "/api")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertFalse(items.contains { $0.name == "chainid" || $0.name == "apikey" })
    }

    func testUnknownHistoryHostNeverReceivesUnifiedExplorerKey() throws {
        let url = try EtherscanHistoryOperationFactory.historyURL(
            address: "0x1234567890123456789012345678901234567890",
            baseURL: XCTUnwrap(URL(string: "https://example.org/api")),
            chainId: "56", action: "txlist", unifiedAPIKey: "unified-test-key"
        )
        XCTAssertEqual(url.host, "example.org")
        XCTAssertFalse(url.absoluteString.contains("unified-test-key"))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertFalse(items.contains { $0.name == "apikey" })
    }

    func testProviderErrorDoesNotDecodeAsEmptyHistory() throws {
        for json in [
            #"{"status":"0","message":"NOTOK","result":"Invalid API Key"}"#,
            #"{"status":"0","message":"NOTOK","result":[]}"#,
            #"{"status":"1","message":"OK","result":"Max rate limit reached"}"#,
            #"{"status":"0","message":"No transactions found","result":[{}]}"#
        ] {
            XCTAssertThrowsError(try JSONDecoder().decode(
                EtherscanHistoryResponse.self, from: Data(json.utf8)
            )) { XCTAssertEqual($0 as? EtherscanHistoryError, .providerRejected) }
        }
    }

    func testExplicitNoTransactionsResponseIsEmpty() throws {
        for result in ["[]", #""No transactions found""#] {
            let json = #"{"status":"0","message":"No transactions found","result":\#(result)}"#
            let response = try JSONDecoder().decode(
                EtherscanHistoryResponse.self, from: Data(json.utf8)
            )
            XCTAssertTrue(response.result.isEmpty)
        }
    }

    func testSuccessfulTransactionStillDecodes() throws {
        let json = #"""
        {"status":"1","message":"OK","result":[{
          "hash":"0xabc","timeStamp":"1710000000","value":"42",
          "gas":"21000","gasPrice":"10","gasUsed":"21000"
        }]}
        """#
        let response = try JSONDecoder().decode(
            EtherscanHistoryResponse.self, from: Data(json.utf8)
        )
        XCTAssertEqual(response.result.count, 1)
        XCTAssertEqual(response.result.first?.hash, "0xabc")
        XCTAssertEqual(response.result.first?.timestampInSeconds, 1_710_000_000)
    }

    func testUnavailableHistoryShowsServiceErrorInsteadOfEmptyHistory() {
        let controller = WalletTransactionHistoryViewController(
            presenter: HistoryPresenterFixture(),
            localizationManager: LocalizationManager.shared
        )
        controller.loadViewIfNeeded()
        controller.didReceive(state: .unavailable)

        XCTAssertTrue(controller.shouldDisplayEmptyState)
        XCTAssertEqual(
            controller.titleForEmptyState,
            R.string.localizable.walletTransactionHistoryErrorMessage(
                preferredLanguages: controller.selectedLocale.rLanguages
            )
        )
        XCTAssertNotEqual(
            controller.titleForEmptyState,
            R.string.localizable.walletTransactionHistoryEmptyMessage(
                preferredLanguages: controller.selectedLocale.rLanguages
            )
        )
    }
}

final class HistoryProviderFailureTests: XCTestCase {
    func testOklinkProviderErrorCannotBecomeEmptyHistory() throws {
        let failure = try JSONDecoder().decode(
            OklinkHistoryResponse.self,
            from: Data(#"{"code":"500","msg":"rate limited","data":[]}"#.utf8)
        )
        XCTAssertThrowsError(try failure.validatedData()) {
            XCTAssertEqual($0 as? OklinkHistoryError, .providerRejected)
        }
        let empty = try JSONDecoder().decode(
            OklinkHistoryResponse.self,
            from: Data(#"{"code":"0","msg":"","data":[]}"#.utf8)
        )
        XCTAssertTrue(try empty.validatedData().isEmpty)
    }
}

final class KaiaScanHistoryOperationFactoryTests: XCTestCase {
    private let address = "0x1234567890123456789012345678901234567890"
    private let contract = "0xabcdefabcdefabcdefabcdefabcdefabcdefabcd"

    private func decode(_ json: String) throws -> KaiaHistoryResponse {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(KaiaHistoryResponse.self, from: Data(json.utf8))
    }

    func testCurrentCatalogueKaiaRoutesUseNativeProviderWithoutForwardingLegacySelector() throws {
        let routes = [
            ("8217", "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=KAIA", "mainnet-oapi.kaiascan.io"),
            ("1001", "https://api-baobab.klaytnscope.com/v2/", "kairos-oapi.kaiascan.io")
        ]
        for (chainId, source, expectedHost) in routes {
            let url = try XCTUnwrap(URL(string: source))
            let request = try KaiaHistoryOperationFactory.historyRequest(
                address: address, route: .init(configuredURL: url, chainId: chainId),
                tokenContract: nil, pagination: Pagination(count: 20), apiKey: "synthetic-kaia-key"
            ).request
            XCTAssertEqual(request.url?.host, expectedHost)
            XCTAssertEqual(request.url?.path, "/api/v1/accounts/\(address)/transactions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-kaia-key")
            XCTAssertFalse(try XCTUnwrap(request.url).absoluteString.contains("chainShortName"))
            XCTAssertFalse(try XCTUnwrap(request.url).absoluteString.contains("synthetic-kaia-key"))
        }
    }

    func testCurrentCatalogueRoutesSelectKaiaFactoryBeforeGenericProviders() throws {
        let storage: CoreDataRepository<TransactionHistoryItem, CDTransactionHistoryItem> =
            SubstrateDataStorageFacade.shared.createRepository()
        let cases = [
            ("8217", "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=KAIA", true),
            ("1001", "https://api-baobab.klaytnscope.com/v2/", true),
            ("56", "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=BSC", false)
        ]
        for (chainId, source, isKaia) in cases {
            let chain = ChainModel(
                rank: nil, disabled: false, chainId: chainId, parentId: nil, paraId: nil,
                name: "Fixture", assets: [], xcm: nil, nodes: [], addressPrefix: 0, icon: nil,
                options: nil, externalApi: .init(
                    staking: nil,
                    history: .init(type: "subsquid", url: try XCTUnwrap(URL(string: source))),
                    crowdloans: nil, explorers: nil
                ), customNodes: nil, iosMinAppVersion: nil, identityChain: nil
            )
            let factory = HistoryOperationFactoriesAssembly.createOperationFactory(
                chain: chain, txStorage: AnyDataProviderRepository(storage)
            )
            XCTAssertEqual(factory is KaiaHistoryOperationFactory, isKaia)
            if !isKaia { XCTAssertTrue(factory is OklinkHistoryOperationFactory) }
        }
    }

    func testLegacyCatalogueSelectorCannotChangeNetworkHostOrCredentialDestination() throws {
        let invalidRoutes = [
            ("56", "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=KAIA"),
            ("8217", "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=BSC"),
            ("8217", "https://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=KAIA&chainShortName=BSC"),
            ("8217", "https://www.oklink.com/other?chainShortName=KAIA"),
            ("8217", "https://www.oklink.com.evil.example/api/v5/explorer/address/transaction-list?chainShortName=KAIA"),
            ("8217", "http://www.oklink.com/api/v5/explorer/address/transaction-list?chainShortName=KAIA"),
            ("1001", "https://api-baobab.klaytnscope.com/v2/?token=unexpected"),
            ("8217", "https://api-baobab.klaytnscope.com/v2/"),
            ("1001", "https://api-baobab.klaytnscope.com.evil.example/v2/"),
            ("1001", "https://user@api-baobab.klaytnscope.com/v2/"),
            ("1001", "https://api-baobab.klaytnscope.com/v2/#fragment")
        ]
        for (chainId, source) in invalidRoutes {
            let url = try XCTUnwrap(URL(string: source))
            XCTAssertThrowsError(try KaiaHistoryOperationFactory.historyRequest(
                address: address, route: .init(configuredURL: url, chainId: chainId),
                tokenContract: nil, pagination: Pagination(count: 20), apiKey: "synthetic-kaia-key"
            )) { XCTAssertEqual($0 as? KaiaHistoryError, .invalidEndpoint) }
        }
    }

    func testLegacyScopeMainnetRoutesToNativeKaiaScanWithBearerKey() throws {
        let source = try XCTUnwrap(URL(string: "https://scope.klaytn.com/api/v1"))
        let result = try KaiaHistoryOperationFactory.historyRequest(
            address: address,
            route: .init(configuredURL: source, chainId: "8217"),
            tokenContract: nil,
            pagination: Pagination(count: 20),
            apiKey: "synthetic-kaia-key"
        )
        XCTAssertEqual(result.page, 1)
        XCTAssertEqual(result.request.url?.host, "mainnet-oapi.kaiascan.io")
        XCTAssertEqual(result.request.url?.path, "/api/v1/accounts/\(address)/transactions")
        XCTAssertEqual(result.request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic-kaia-key")
        let requestURL = try XCTUnwrap(result.request.url)
        let query = try XCTUnwrap(URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) })["page"], "1")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) })["size"], "20")
        XCTAssertFalse(try XCTUnwrap(result.request.url).absoluteString.contains("synthetic-kaia-key"))
    }

    func testKaiaTokenRouteBindsContractAndNextPage() throws {
        let source = try XCTUnwrap(URL(string: "https://mainnet-oapi.kaiascan.io/api/v1"))
        let result = try KaiaHistoryOperationFactory.historyRequest(
            address: address,
            route: .init(configuredURL: source, chainId: "8217"),
            tokenContract: contract,
            pagination: Pagination(count: 20, context: ["kaiaPage": "2"]),
            apiKey: "synthetic-kaia-key"
        )
        XCTAssertEqual(result.page, 2)
        XCTAssertEqual(result.request.url?.path, "/api/v1/accounts/\(address)/token-transfers")
        let requestURL = try XCTUnwrap(result.request.url)
        let query = try XCTUnwrap(URLComponents(url: requestURL, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value) })
        XCTAssertEqual(values["page"], "2")
        XCTAssertEqual(values["contractAddress"], contract)
    }

    func testWrongKaiaNetworkUntrustedEndpointAndMissingKeyFailClosed() throws {
        let source = try XCTUnwrap(URL(string: "https://mainnet-oapi.kaiascan.io/api/v1"))
        let params = Pagination(count: 20)
        XCTAssertThrowsError(try KaiaHistoryOperationFactory.historyRequest(
            address: address, route: .init(configuredURL: source, chainId: "1001"),
            tokenContract: nil, pagination: params, apiKey: "synthetic-kaia-key"
        )) { XCTAssertEqual($0 as? KaiaHistoryError, .invalidEndpoint) }
        let untrusted = try XCTUnwrap(URL(string: "https://scope.klaytn.com.evil.example/api/v1"))
        XCTAssertThrowsError(try KaiaHistoryOperationFactory.historyRequest(
            address: address,
            route: .init(configuredURL: untrusted, chainId: "8217"),
            tokenContract: nil, pagination: params, apiKey: "synthetic-kaia-key"
        )) { XCTAssertEqual($0 as? KaiaHistoryError, .invalidEndpoint) }
        XCTAssertThrowsError(try KaiaHistoryOperationFactory.historyRequest(
            address: address, route: .init(configuredURL: source, chainId: "8217"),
            tokenContract: nil, pagination: params, apiKey: ""
        )) { XCTAssertEqual($0 as? KaiaHistoryError, .missingAPIKey) }
        XCTAssertThrowsError(try KaiaHistoryOperationFactory.historyRequest(
            address: address, route: .init(configuredURL: source, chainId: "8217"),
            tokenContract: nil, pagination: Pagination(count: 20, context: ["kaiaPage": "0"]),
            apiKey: "synthetic-kaia-key"
        )) { XCTAssertEqual($0 as? KaiaHistoryError, .invalidPagination) }
    }

    func testNativeAmountsFeesAndStatusRemainExactDecimals() throws {
        let json = #"""
        {"results":[{
          "transaction_hash":"0xabc","datetime":"2026-07-23T04:55:58.177Z",
          "from":"0x1234567890123456789012345678901234567890",
          "to":"0xabcdefabcdefabcdefabcdefabcdefabcdefabcd",
          "amount":0.123456789012345678,"transaction_fee":0.000042000000000001,
          "status":{"status":"Success"}
        }],"paging":{"total_count":1,"current_page":1,"last":true,"total_page":1}}
        """#
        let result = try decode(json).validatedTransactions(page: 1, address: address, tokenContract: nil)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.amount, Decimal(string: "0.123456789012345678"))
        XCTAssertEqual(result.first?.transactionFee, Decimal(string: "0.000042000000000001"))
        XCTAssertEqual(result.first?.timestampInSeconds, 1_784_782_558)
        XCTAssertEqual(result.first?.status?.status, "Success")
    }

    func testTokenTransferBindsAccountAndContractWithoutInventingNetworkFee() throws {
        let json = #"""
        {"results":[{
          "transaction_hash":"0xabc","datetime":"2026-07-23T04:55:58.177Z",
          "from":"0x1234567890123456789012345678901234567890",
          "to":"0xabcdefabcdefabcdefabcdefabcdefabcdefabcd",
          "amount":42.123456789012345678,
          "contract":{"contract_address":"0xabcdefabcdefabcdefabcdefabcdefabcdefabcd"}
        }],"paging":{"total_count":2,"current_page":2,"last":false,"total_page":3}}
        """#
        let result = try decode(json).validatedTransactions(page: 2, address: address, tokenContract: contract)
        XCTAssertEqual(result.first?.amount, Decimal(string: "42.123456789012345678"))
        XCTAssertNil(result.first?.transactionFee)
    }

    func testFeePayerOnlyActivityDoesNotBecomeAnIncomingTransfer() throws {
        let json = #"""
        {"results":[{
          "transaction_hash":"0xfee-only","datetime":"2026-07-23T04:55:58.177Z",
          "from":"0x1111111111111111111111111111111111111111",
          "to":"0x2222222222222222222222222222222222222222",
          "fee_payer":"0x1234567890123456789012345678901234567890",
          "amount":5,"transaction_fee":0.001,
          "status":{"status":"Success"}
        },{
          "transaction_hash":"0xreceived","datetime":"2026-07-23T04:56:58.177Z",
          "from":"0x1111111111111111111111111111111111111111",
          "to":"0x1234567890123456789012345678901234567890",
          "amount":2,"transaction_fee":0.001,
          "status":{"status":"Success"}
        }],"paging":{"total_count":2,"current_page":1,"last":true,"total_page":1}}
        """#
        let result = try decode(json).validatedTransactions(page: 1, address: address, tokenContract: nil)
        XCTAssertEqual(result.map(\.transactionHash), ["0xreceived"])
    }

    func testProviderFailureAndWrongContractCannotAppearAsEmptyHistory() throws {
        for json in [
            #"{"success":false,"code":500,"result":[]}"#,
            #"{"results":[],"paging":{"total_count":1,"current_page":1,"last":false,"total_page":2}}"#,
            #"{"results":[],"paging":{"total_count":0,"current_page":2,"last":true,"total_page":0}}"#
        ] {
            if let response = try? decode(json) {
                XCTAssertThrowsError(try response.validatedTransactions(
                    page: 1, address: address, tokenContract: nil
                )) {
                    XCTAssertEqual($0 as? KaiaHistoryError, .providerRejected)
                }
            } else {
                XCTAssertThrowsError(try decode(json))
            }
        }
        let wrongContract = #"""
        {"results":[{
          "transaction_hash":"0xabc","datetime":"2026-07-23T04:55:58.177Z",
          "from":"0x1234567890123456789012345678901234567890",
          "to":"0xabcdefabcdefabcdefabcdefabcdefabcdefabcd","amount":1.5,
          "contract":{"contract_address":"0x1111111111111111111111111111111111111111"}
        }],"paging":{"total_count":1,"current_page":1,"last":true,"total_page":1}}
        """#
        XCTAssertThrowsError(try decode(wrongContract).validatedTransactions(
            page: 1, address: address, tokenContract: contract
        )) {
            XCTAssertEqual($0 as? KaiaHistoryError, .providerRejected)
        }
        let unrelatedAccount = #"""
        {"results":[{
          "transaction_hash":"0xabc","datetime":"2026-07-23T04:55:58.177Z",
          "from":"0x1111111111111111111111111111111111111111",
          "to":"0x2222222222222222222222222222222222222222","amount":1.5,
          "contract":{"contract_address":"0xabcdefabcdefabcdefabcdefabcdefabcdefabcd"}
        }],"paging":{"total_count":1,"current_page":1,"last":true,"total_page":1}}
        """#
        XCTAssertThrowsError(try decode(unrelatedAccount).validatedTransactions(
            page: 1, address: address, tokenContract: contract
        )) {
            XCTAssertEqual($0 as? KaiaHistoryError, .providerRejected)
        }
        let empty = try decode(
            #"{"results":[],"paging":{"total_count":0,"current_page":1,"last":true,"total_page":0}}"#
        )
        XCTAssertTrue(try empty.validatedTransactions(page: 1, address: address, tokenContract: nil).isEmpty)
        let documentedEmpty = try decode(
            #"{"results":[],"paging":{"total_count":0,"current_page":0,"last":true,"total_page":0}}"#
        )
        XCTAssertTrue(try documentedEmpty.validatedTransactions(page: 1, address: address, tokenContract: nil).isEmpty)
    }
}

private final class HistoryPresenterFixture: WalletTransactionHistoryPresenterProtocol {
    func setup(with _: WalletTransactionHistoryViewProtocol) {}
    func loadNext() -> Bool {
        false
    }

    func didSelect(viewModel _: WalletTransactionHistoryCellViewModel) {}
    func didTapFiltersButton() {}
    func didChangeFiltersSliderValue(index _: Int) {}
}

private struct ReefRewardFixture: RewardOrSlashData {
    let identifier: String
    var timestamp: String { "0" }
    var address: String { "address" }
    var rewardInfo: RewardOrSlash? { nil }
}
