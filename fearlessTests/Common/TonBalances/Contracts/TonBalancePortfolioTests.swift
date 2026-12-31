import SSFModels
import XCTest
@testable import fearless

@MainActor
final class TonBalancePortfolioTests: TonBalanceTestCase {
    func testFullPortfolioCombinesNativeReturnedJettonAndKnownOmissionInCache() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.native(), TonBalanceModels.jetton(),
                                           TonBalanceModels.jetton(TonBalanceModels.otherTokenRoot)])
        let values = try await fixture.all()
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual((values[try fixture.asset().chainAssetId] ?? nil)?.data.sendAvailable, 100)
        XCTAssertEqual(
            (values[try fixture.asset(TonBalanceModels.tokenRoot).chainAssetId] ?? nil)?.data.sendAvailable,
            42
        )
        XCTAssertEqual(
            (values[try fixture.asset(TonBalanceModels.otherTokenRoot).chainAssetId] ?? nil)?.data.sendAvailable,
            0
        )
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
        try await assertCached(0, id: TonBalanceModels.otherTokenRoot, fixture: fixture)
        XCTAssertEqual(fixture.http.requests.count, 3)
    }

    func testNewUnverifiedJettonIsDiscoveredUnderItsTokenRootRatherThanItsOwnerWallet() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.native()])
        try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(verification: "none")]])
        let values = try await fixture.all()
        XCTAssertEqual(Set(values.keys), Set([ChainAssetId(chainId: "ton:mainnet", assetId: "TON"),
                                              ChainAssetId(
                                                  chainId: "ton:mainnet",
                                                  assetId: TonBalanceModels.tokenRoot
                                              )]))
        let discovered = ChainAsset(chain: fixture.chain, asset: TonBalanceModels.jetton())
        XCTAssertEqual(AssetTrustResolver.metadataTrust(for: discovered).trust, .unverified)
        XCTAssertEqual(AssetTrustResolver.metadataTrust(for: discovered).provenance, .indexer)
        try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
        let rows = try await fixture.persisted()
        XCTAssertNil(rows[try fixture.key(TonBalanceModels.ownerWallet)])
    }

    func testAJettonLabelTheAppDoesNotKnowHidesNoBalance() async throws {
        // tonapi.io added "graylist" after the app's client was generated. One such jetton made the whole
        // answer unreadable, so the wallet showed no TON at all.
        for label in ["graylist", "a label added later"] {
            let fixture = try fixture(assets: [TonBalanceModels.native()])
            try fixture.http.set("jettons", json: ["balances": [
                TonBalanceModels.jettonJSON(verification: label),
                TonBalanceModels.jettonJSON(
                    tokenRoot: TonBalanceModels.otherTokenRoot, wallet: TonBalanceModels.otherWallet, balance: "77"
                )
            ]])
            let values = try await fixture.all()
            XCTAssertEqual(values.count, 3)
            try await assertCached(100, id: "TON", native: true, fixture: fixture)
            try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
            try await assertCached(77, id: TonBalanceModels.otherTokenRoot, fixture: fixture)
            let labelled = ChainAsset(chain: fixture.chain, asset: TonBalanceModels.jetton())
            XCTAssertEqual(AssetTrustResolver.metadataTrust(for: labelled).trust, .unverified)
        }
    }

    func testAFailedJettonListKeepsTheFreshTonBalanceAndTheEarlierJettonBalance() async throws {
        let replies: [(Any, Int)] = [
            (["error": "rate limit: synthetic"], 429),
            (["balances": [TonBalanceModels.jettonJSON(tokenRoot: "invalid")]], 200)
        ]
        for (json, status) in replies {
            let fixture = try fixture()
            _ = try await fixture.all()
            await fixture.operations.drain()
            try fixture.http.set("account", json: TonBalanceModels.accountJSON(balance: 250))
            try fixture.http.set("jettons", json: json, status: status)
            let ton = try fixture.asset().chainAssetId
            do {
                _ = try await fixture.subject.fetchAccountInfos(for: fixture.chain, wallet: fixture.wallet)
                XCTFail("A scan that could not read the jettons has failed")
            } catch let error as IncompleteAccountInfosError {
                XCTAssertEqual(Set(error.accountInfos.keys), [ton])
                XCTAssertEqual((error.accountInfos[ton] ?? nil)?.data.sendAvailable, 250)
                XCTAssertEqual(
                    error.unreadChainAssetIds, [try fixture.asset(TonBalanceModels.tokenRoot).chainAssetId]
                )
            }
            try await assertCached(250, id: "TON", native: true, fixture: fixture)
            try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
        }
    }

    func testRefusedAccountAndJettonRequestsAreSentAgainUntilTheBalancesArrive() async throws {
        let fixture = try fixture()
        fixture.http.refuse("account", count: 2)
        fixture.http.refuse("jettons", count: 1)
        let values = try await fixture.all()
        XCTAssertEqual((values[try fixture.asset().chainAssetId] ?? nil)?.data.sendAvailable, 100)
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        try await assertCached(42, id: TonBalanceModels.tokenRoot, fixture: fixture)
        XCTAssertEqual(fixture.http.requestCount("account"), 3)
        XCTAssertEqual(fixture.http.requestCount("jettons"), 2)
    }

    func testTheTonBalanceIsStoredWhileTheJettonListIsStillOnItsWay() async throws {
        let fixture = try fixture()
        let started = expectation(description: "Jetton request started")
        let stopped = expectation(description: "Jetton request stopped")
        fixture.http.set("jettons", reply: .held(started, stopped))
        let scan = Task { try await fixture.subject.fetchAccountInfos(for: fixture.chain, wallet: fixture.wallet) }
        await fulfillment(of: [started], timeout: 10)
        let key = try fixture.key("TON", native: true)
        let deadline = Date().addingTimeInterval(10)
        while try await fixture.persisted()[key] == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
        scan.cancel()
        await expectFailure { _ = try await scan.value }
        await fulfillment(of: [stopped], timeout: 10)
    }

    func testAFailedTonBalanceIsNeverReportedAsReadWhenOnlyTheJettonsArrived() async throws {
        let fixture = try fixture()
        try fixture.http.set("account", json: ["error": "rate limit: synthetic"], status: 429)
        do {
            _ = try await fixture.subject.fetchAccountInfos(for: fixture.chain, wallet: fixture.wallet)
            XCTFail("The coin's balance was not read")
        } catch {
            XCTAssertFalse(error is IncompleteAccountInfosError)
        }
        let rows = try await fixture.persisted()
        XCTAssertNil(rows[try fixture.key("TON", native: true)])
    }

    func testVerifiedDiscoveryIsExplicitlyIndexerVerified() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.native()])
        _ = try await fixture.all()
        let discovered = ChainAsset(chain: fixture.chain, asset: TonBalanceModels.jetton())
        let trust = AssetTrustResolver.metadataTrust(for: discovered)
        XCTAssertEqual(trust.trust, .verified)
        XCTAssertEqual(trust.provenance, .indexer)
        let injected = await fixture.injector.jettons
        XCTAssertEqual(injected.first?.1.first?.item.jettonInfo.name, "Indexer synthetic Jetton")
        XCTAssertEqual(injected.first?.1.first?.item.jettonInfo.fractionDigits, 9)
    }

    func testUnverifiedEndpointMetadataCannotDowngradeAKnownRegistryAsset() async throws {
        let fixture = try fixture()
        try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(verification: "none")]])
        _ = try await fixture.all()
        let trust = AssetTrustResolver.metadataTrust(for: try fixture.asset(TonBalanceModels.tokenRoot))
        XCTAssertEqual(trust.trust, .verified)
        XCTAssertEqual(trust.provenance, .registry)
    }

    func testSubsetFetchReturnsAndCachesOnlyRequestedAssetIdentities() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.native(), TonBalanceModels.jetton(),
                                           TonBalanceModels.jetton(TonBalanceModels.otherTokenRoot)])
        try fixture.http.set("jettons", json: ["balances": [TonBalanceModels.jettonJSON(),
                                                            TonBalanceModels.jettonJSON(
                                                                tokenRoot: TonBalanceModels.otherTokenRoot,
                                                                wallet: TonBalanceModels.otherWallet,
                                                                balance: "77"
                                                            )]])
        let selected = try [fixture.asset(), fixture.asset(TonBalanceModels.tokenRoot)]
        let values = try await fixture.subset(selected)
        let accountHex = String(repeating: "11", count: 32)
        XCTAssertEqual(Set(values.keys), Set(["TON:ton:mainnet:" + accountHex,
                                              TonBalanceModels.tokenRoot + ":ton:mainnet:" + accountHex]))
        let rows = try await fixture.persisted()
        XCTAssertEqual(rows.count, 2)
        XCTAssertNil(rows[try fixture.key(TonBalanceModels.otherTokenRoot)])
        let injected = await fixture.injector.jettons
        XCTAssertEqual(
            injected.first?.1.count,
            2,
            "Catalog injection still observes the complete authoritative response"
        )
        let accountURL = try XCTUnwrap(
            fixture.http.requests
                .first { $0.url?.path.hasSuffix("/jettons") == false && $0.url?.path != "/v2/rates" }?.url
        )
        XCTAssertFalse(
            accountURL.path.contains(TonBalanceModels.rawAccount),
            "Subset endpoint uses a friendly owner address"
        )
    }

    func testSubsetOmissionZerosTheRequestedKnownJetton() async throws {
        let fixture = try fixture()
        try fixture.http.set("jettons", json: ["balances": []])
        let values = try await fixture.subset([fixture.asset(), fixture.asset(TonBalanceModels.tokenRoot)])
        XCTAssertEqual(values.count, 2)
        try await assertCached(0, id: TonBalanceModels.tokenRoot, fixture: fixture)
    }

    func testMissingUtilityAssetFailsBeforeAnyHTTPOrCacheWork() async throws {
        let fixture = try fixture(assets: [TonBalanceModels.jetton()])
        await expectFailure {
            _ = try await fixture.subject.fetchAccountInfos(for: fixture.chain, wallet: fixture.wallet)
        }
        await expectFailure { _ = try await fixture.subject.fetchAccountInfos(for: [], wallet: fixture.wallet) }
        XCTAssertTrue(fixture.http.requests.isEmpty)
        let rows = try await fixture.persisted()
        XCTAssertTrue(rows.isEmpty)
    }

    func testMissingSelectedChainAccountFailsEveryPublicFetchWithoutHTTP() async throws {
        let fixture = try fixture(account: nil)
        await expectFailure { _ = try await fixture.native() }
        await expectFailure {
            _ = try await fixture.subject.fetchAccountInfos(for: fixture.chain, wallet: fixture.wallet)
        }
        await expectFailure {
            _ = try await fixture.subject.fetchAccountInfos(for: [fixture.asset()], wallet: fixture.wallet)
        }
        XCTAssertTrue(fixture.http.requests.isEmpty)
    }

    func testRequestedNetworkControlsEndpointInjectionAndCacheNamespace() async throws {
        let fixture = try fixture(chainId: "ton:testnet")
        fixture.registry.factory = TonAPIClientFactory(
            tonAPIURL: try TonBalanceModels.requireURL("https://other-network.invalid"),
            token: ""
        )
        let values = try await fixture.all()
        XCTAssertTrue(values.keys.allSatisfy { $0.chainId == "ton:testnet" })
        XCTAssertTrue(fixture.http.requests.allSatisfy { $0.url?.host == "ton-balance.invalid" })
        let native = await fixture.injector.native
        let jettons = await fixture.injector.jettons
        XCTAssertTrue(native.isEmpty, "Testnet Toncoin has no fiat quote")
        XCTAssertFalse(fixture.http.requests.contains { $0.url?.path == "/v2/rates" })
        XCTAssertEqual(jettons.first?.0, "ton:testnet")
        let delivered = try XCTUnwrap(jettons.first?.1.first)
        XCTAssertTrue(delivered.priceData.isEmpty, "Mainnet Jetton prices must not enter testnet balances")
        try await assertCached(100, id: "TON", native: true, fixture: fixture)
    }

    func testUnavailableConfiguredFactoryFallsBackToTheSelectedRegistryNode() async throws {
        let fixture = try fixture()
        fixture.registry.factory = nil
        _ = try await fixture.native()
        XCTAssertEqual(fixture.http.requests.count, 2)
        XCTAssertTrue(fixture.http.requests.allSatisfy { $0.url?.host == "ton-balance.invalid" })
    }

    func testInvalidSelectedAccountBytesDoNotReachHTTPOrCache() async throws {
        let fixture = try fixture(account: Data(repeating: 1, count: 31))
        await expectFailure { _ = try await fixture.native() }
        XCTAssertTrue(fixture.http.requests.isEmpty)
        let rows = try await fixture.persisted()
        XCTAssertTrue(rows.isEmpty)
    }

    func testInvalidRegistryNodeIsRejectedBeforeCreatingARequest() async throws {
        let fixture = try fixture()
        let invalid = try TonBalanceModels.chain(assets: [TonBalanceModels.native()], host: "ton-balance.invalid/path")
        await expectFailure {
            _ = try await fixture.subject.fetchAccountInfo(
                for: ChainAsset(chain: invalid, asset: TonBalanceModels.native()), wallet: fixture.wallet
            )
        }
        XCTAssertTrue(fixture.http.requests.isEmpty)
        let rows = try await fixture.persisted()
        XCTAssertTrue(rows.isEmpty)
    }

    func testUnsupportedAssetTypeKeepsAnUnknownBalanceRatherThanInventingZero() async throws {
        let unsupported = AssetModel(
            id: "unsupported",
            name: "Unknown",
            symbol: "UNKNOWN",
            precision: 9,
            isUtility: false,
            isNative: false,
            type: nil
        )
        let fixture = try fixture(assets: [unsupported])
        let result = try await fixture.subject.fetchAccountInfo(
            for: fixture.asset("unsupported"),
            wallet: fixture.wallet
        )
        XCTAssertNil(result)
        XCTAssertTrue(fixture.http.requests.isEmpty)
        let rows = try await fixture.persisted()
        let key = try fixture.key("unsupported", native: true)
        XCTAssertTrue(rows.keys.contains(key))
        XCTAssertNil(rows[key] ?? nil)
    }
}
