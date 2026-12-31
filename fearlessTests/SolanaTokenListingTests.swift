@testable import fearless
import XCTest

/// Who names a wallet's token accounts when the first node does not, and what is shown when nobody does.
final class SolanaTokenListingTests: XCTestCase {
    // MARK: - The first node is down

    func testTheNextNodeListsTheTokensHoweverTheFirstOneFails() async throws {
        let failures: [(String, SolanaListingNet.Answer)] = [
            ("refused connection", .failure(URLError(.cannotConnectToHost))),
            ("timeout", .failure(URLError(.timedOut))),
            ("unknown host", .failure(URLError(.cannotFindHost))),
            ("403", .failure(UniversalWalletHTTPTransportError.httpStatusCode(403, Data("Request blocked".utf8)))),
            ("429", .failure(UniversalWalletHTTPTransportError.rateLimited(statusCode: 429, retryAfter: 60))),
            ("500", .failure(UniversalWalletHTTPTransportError.httpStatusCode(500, Data()))),
            ("JSON-RPC refusal", .error(-32010)),
            ("not JSON", .raw("<html>Bad gateway</html>")),
            ("no list", .result(["context": ["slot": 9]])),
            ("somebody else's account in the list", .foreignAccount)
        ]
        for (name, failure) in failures {
            let net = SolanaListingNet()
            net.hold(Self.usdc, "2500000")
            net.hold(Self.token2022, "7", program: .token2022)
            net.answers["a.node getTokenAccountsByOwner"] = failure
            let sync = try net.sync()

            for _ in 0 ..< 2 {
                let shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
                XCTAssertEqual(shown.nativeBalance.amount, "2500000000", name)
                XCTAssertFalse(shown.tokenBalancesUnavailable, name)
                XCTAssertNil(shown.readTokenMints, name)
                XCTAssertEqual(net.amounts(shown), [Self.usdc: "2500000", Self.token2022: "7"], name)
            }
            XCTAssertEqual(net.count("a.node", "getTokenAccountsByOwner"), 1, "\(name): it is left alone for a while")
            XCTAssertEqual(net.count("a.node", "getBalance"), 2, "\(name): it still serves everything else")
            XCTAssertEqual(net.count("moltnode.ag") + net.count("api.jup.ag"), 0, "\(name): a node was enough")
        }
    }

    func testANodeThatNeverAnswersIsNotWaitedOnTwice() async throws {
        let net = SolanaListingNet()
        net.answers["a.node *"] = .failure(URLError(.timedOut))
        let sync = try net.sync()
        for _ in 0 ..< 2 {
            let shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTAssertEqual(shown.nativeBalance.amount, "2500000000")
        }
        XCTAssertEqual(net.count("a.node"), 2, "Once for SOL and once for the listing")
        XCTAssertEqual(Set(net.requests.filter { $0.host == "a.node" }.map(\.timeout)), [SolanaRpcClient.readTimeout])
    }

    // MARK: - How many accounts one node reads at once

    func testAWalletWithManyTokensIsReadInTensWhileTheFirstNodeIsDown() async throws {
        let net = SolanaListingNet()
        let held = try Self.holdManyTokens(net, count: 25)
        net.refuseListing()
        net.answers["a.node *"] = .failure(URLError(.cannotConnectToHost))
        let sync = try net.sync()
        for _ in 0 ..< 2 {
            let shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTAssertFalse(shown.tokenBalancesUnavailable)
            XCTAssertEqual(net.amounts(shown), held)
        }
        // The 25 accounts and the associated accounts of USDC and USDT under both token programs.
        let sizes = net.requests.filter { $0.host == SolanaListingNet.publicnode && $0.accounts > 0 }.map(\.accounts)
        XCTAssertEqual(sizes, [10, 10, 9, 10, 10, 9])
    }

    func testANodeWithoutThatLimitIsAskedOnceForAHundred() async throws {
        let net = SolanaListingNet()
        let held = try Self.holdManyTokens(net, count: 120)
        net.refuseListing()
        let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertEqual(net.amounts(shown), held)
        XCTAssertEqual(net.requests.filter { $0.accounts > 0 }.map(\.accounts), [100, 24])
        XCTAssertEqual(net.count(SolanaListingNet.publicnode, "getMultipleAccounts"), 0)
    }

    func testANodeThatStopsHalfwayIsReplacedForTheWholeRead() async throws {
        let net = SolanaListingNet()
        net.nodes.reverse()
        let held = try Self.holdManyTokens(net, count: 25)
        net.refuseListing()
        net.accountReadsLeft[SolanaListingNet.publicnode] = 2
        let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertFalse(shown.tokenBalancesUnavailable)
        XCTAssertEqual(net.amounts(shown), held)
        XCTAssertEqual(net.requests.filter { $0.accounts > 0 }.map(\.host), Array(repeating: SolanaListingNet.publicnode, count: 3) + ["a.node"])
        XCTAssertEqual(net.requests.last { $0.accounts > 0 }?.accounts, 29, "Nothing is kept from the node that stopped")
    }

    func testAPaymentsAccountsComeFromOneAnswerOrTheReasonIsNamed() async throws {
        let addresses = try Self.addresses(18)
        func read(_ net: SolanaListingNet, _ client: SolanaFailoverRpcClient, sources: Int) async throws -> SolanaTokenPaymentAccounts {
            try await client.tokenPaymentAccounts(
                mint: addresses[0], sources: Array(addresses[1 ... sources]), destination: addresses[17], rpcURL: nil
            )
        }
        func sizes(_ net: SolanaListingNet, _ host: String) -> [Int] {
            net.requests.filter { $0.host == host && $0.accounts > 0 }.map(\.accounts)
        }

        let healthy = SolanaListingNet()
        let all = try await read(healthy, healthy.client(), sources: 16)
        XCTAssertEqual(all.sources.count, 16)
        XCTAssertEqual(sizes(healthy, "a.node"), [18])

        for failure in [URLError.Code.cannotConnectToHost, .timedOut] {
            let net = SolanaListingNet()
            net.answers["a.node *"] = .failure(URLError(failure))
            let client = try net.client()
            let eight = try await read(net, client, sources: 8)
            XCTAssertEqual(eight.sources.count, 8)
            XCTAssertEqual(sizes(net, SolanaListingNet.publicnode), [10])

            do {
                _ = try await read(net, client, sources: 9)
                XCTFail("Nobody could have read eleven accounts at once")
            } catch {
                XCTAssertEqual(error as? SolanaTransferRefusal, .tokenAccountsUnreadable)
            }
            XCTAssertEqual(sizes(net, SolanaListingNet.publicnode), [10], "It is not asked for what it refuses")
            _ = try await read(net, client, sources: 1)
            XCTAssertEqual(sizes(net, SolanaListingNet.publicnode), [10, 3], "Its record stays clean")
            XCTAssertEqual(net.count("a.node"), 2, "The node that is down is asked last by now")
        }

        let judged = SolanaListingNet()
        judged.answers["a.node getMultipleAccounts"] = .result(["context": ["slot": 9], "value": Array(repeating: NSNull(), count: 11)])
        do {
            _ = try await read(judged, judged.client(), sources: 9)
            XCTFail("The mint does not exist")
        } catch {
            XCTAssertEqual(error as? SolanaTransferRefusal, .unsupportedTokenProgram, "What a node found out is said, not hidden")
        }
    }

    // MARK: - No node lists

    func testMoltNodeNamesTheAccountsAndANodeReadsTheAmounts() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "2500000")
        net.hold(Self.token2022, "7", program: .token2022)
        net.refuseListing()
        let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)

        XCTAssertFalse(shown.tokenBalancesUnavailable)
        XCTAssertNil(shown.readTokenMints, "MoltNode leaves no account out")
        XCTAssertEqual(net.amounts(shown), [Self.usdc: "2500000", Self.token2022: "7"])
        XCTAssertEqual(net.count("api.jup.ag"), 0)
        // The service is asked for a list and nothing else. What an account holds comes from a node that proved its cluster.
        XCTAssertEqual(Set(net.requests.filter { $0.host == "moltnode.ag" }.map(\.method)), ["getTokenAccountsByOwner"])
        let read = try XCTUnwrap(net.requests.lastIndex { $0.method == "getMultipleAccounts" })
        XCTAssertEqual(net.requests[read - 1].method, "getGenesisHash")
        XCTAssertEqual(net.requests[read - 1].host, net.requests[read].host)
    }

    func testAListIsKeptForTwoMinutesAndTheAmountsAreReadEveryTime() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "1")
        net.refuseListing()
        let sync = try net.sync()
        for (seconds, lists) in [(0, 1), (30, 1), (60, 1), (119, 1), (120, 2), (150, 2)] {
            net.now = net.start + TimeInterval(seconds)
            net.hold(Self.usdc, "\(seconds + 1)")
            let shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTAssertEqual(net.amounts(shown), [Self.usdc: "\(seconds + 1)"], "after \(seconds) s")
            XCTAssertEqual(net.count("moltnode.ag"), lists * 2, "after \(seconds) s: one request for each token program")
        }
    }

    func testAnAccountThatClosedSinceItWasListedAsksForANewList() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "1")
        net.hold(Self.token2022, "7", program: .token2022)
        net.refuseListing()
        let sync = try net.sync()
        _ = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        net.close(Self.token2022)
        let shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertFalse(shown.tokenBalancesUnavailable)
        XCTAssertEqual(net.amounts(shown), [Self.usdc: "1"])
        XCTAssertEqual(net.count("moltnode.ag"), 4)
    }

    func testAServiceThatAsksForAPauseGetsItEvenWhenNobodyElseAnswers() async throws {
        let net = SolanaListingNet()
        net.refuseListing()
        net.answers["moltnode.ag *"] = .failure(UniversalWalletHTTPTransportError.rateLimited(statusCode: 429, retryAfter: 300))
        net.answers["api.jup.ag *"] = .failure(UniversalWalletHTTPTransportError.httpStatusCode(500, Data()))
        let sync = try net.sync()
        for (seconds, asked) in [(0, 1), (10, 1), (299, 1), (300, 2)] {
            net.now = net.start + TimeInterval(seconds)
            let shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTAssertTrue(shown.tokenBalancesUnavailable)
            XCTAssertEqual(net.count("moltnode.ag"), asked, "after \(seconds) s")
        }
        XCTAssertEqual(net.count("api.jup.ag"), 4, "One that only failed is asked last, but it is asked")
    }

    func testJupiterStandsInForMoltNodeAndSaysWhatItMayHaveLeftOut() async throws {
        for failure in [
            SolanaListingNet.Answer.failure(URLError(.cannotConnectToHost)), .failure(URLError(.timedOut)),
            .failure(UniversalWalletHTTPTransportError.httpStatusCode(403, Data())),
            .failure(UniversalWalletHTTPTransportError.rateLimited(statusCode: 503, retryAfter: nil)),
            .error(-32601), .raw("no"), .foreignAccount
        ] {
            let net = SolanaListingNet()
            net.hold(Self.usdc, "5")
            net.hold(Self.token2022, "7", program: .token2022)
            net.refuseListing()
            net.answers["moltnode.ag *"] = failure
            let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTAssertFalse(shown.tokenBalancesUnavailable)
            XCTAssertEqual(net.amounts(shown), [Self.usdc: "5", Self.token2022: "7"])
            let read = try XCTUnwrap(shown.readTokenMints)
            XCTAssertTrue(read.isSuperset(of: [Self.usdc, Self.token2022, Self.usdt]))
            XCTAssertFalse(read.contains(Self.nft), "Nobody read it, so nobody may call it zero")
        }
    }

    func testAHeldTokenThatJupiterLeavesOutIsReadDirectly() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "5")
        net.hold(Self.nft, "1")
        let sync = try net.sync()
        // A node listed everything once.
        var shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertEqual(net.amounts(shown), [Self.usdc: "5", Self.nft: "1"])
        net.refuseListing()
        net.answers["moltnode.ag *"] = .error(-32601)
        net.jupiterLeavesOut = [Self.nft]
        shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertEqual(net.amounts(shown), [Self.usdc: "5", Self.nft: "1"])
        // It is really gone: a node says so, not Jupiter.
        net.close(Self.nft)
        shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertEqual(net.amounts(shown), [Self.usdc: "5"])
        XCTAssertEqual(shown.readTokenMints?.contains(Self.nft), true)
    }

    func testAnEmptyAnswerOfJupiterCountsAsNotRead() async throws {
        let net = SolanaListingNet()
        net.hold(Self.nft, "1")
        net.refuseListing()
        net.answers["moltnode.ag *"] = .error(-32601)
        net.jupiterLeavesOut = [Self.nft]
        let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertTrue(shown.tokenBalancesUnavailable)
        XCTAssertTrue(shown.tokenBalances.isEmpty)
    }

    // MARK: - A list is never believed

    func testAListedAccountThatANodeDoesNotConfirmMakesTheWholeListFail() async throws {
        for (name, lie) in [
            ("another wallet's account", SolanaListingNet.Lie.foreign), ("an account that does not exist", .missing),
            ("a wallet", .wallet), ("not an address", .malformed)
        ] {
            let net = SolanaListingNet()
            net.hold(Self.usdc, "5")
            net.refuseListing()
            net.lie = lie
            let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTAssertTrue(shown.tokenBalancesUnavailable, name)
            XCTAssertEqual(net.amounts(shown), [Self.usdc: "5"], "\(name): only what was read directly is left")
            XCTAssertEqual(net.count("moltnode.ag") > 0, true, name)
            XCTAssertEqual(net.count("api.jup.ag"), 1, name)
        }
    }

    func testANodeOfAnotherClusterConfirmsNothing() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "5")
        net.genesis = UniversalWalletRegistry.solanaDevnet.genesisHash
        do {
            let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
            XCTFail("Another cluster's accounts were shown: \(shown)")
        } catch {
            XCTAssertEqual(Set(net.requests.map(\.method)), ["getGenesisHash"])
        }
    }

    func testTheServicesAreAskedAboutTheMainnetOnly() async throws {
        let net = SolanaListingNet(network: UniversalWalletRegistry.solanaDevnet)
        net.refuseListing()
        let shown = try await net.sync().portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertTrue(shown.tokenBalancesUnavailable)
        XCTAssertEqual(net.count("moltnode.ag") + net.count("api.jup.ag"), 0)
    }

    // MARK: - Nobody lists

    func testWithoutAnyListTheKnownAccountsAreReadAndNothingBecomesZero() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "5")
        net.hold(Self.token2022, "7", program: .token2022, address: Self.otherAccount)
        let sync = try net.sync()
        _ = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        net.refuseEveryListing()
        net.hold(Self.usdc, "6")
        net.hold(Self.usdt, "9")
        net.hold(Self.nft, "1")

        var shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertTrue(shown.tokenBalancesUnavailable, "The wallet may hold more")
        XCTAssertEqual(shown.nativeBalance.amount, "2500000000")
        // USDC and USDT at their usual accounts, and the token held before at its unusual one. Nobody knows of the NFT.
        XCTAssertEqual(net.amounts(shown), [Self.usdc: "6", Self.usdt: "9", Self.token2022: "7"])

        // An account that is empty or closed says nothing about the token's other accounts: it is left out, not zero.
        net.hold(Self.usdc, "0")
        net.close(Self.token2022)
        shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertTrue(shown.tokenBalancesUnavailable)
        XCTAssertEqual(net.amounts(shown), [Self.usdt: "9"])

        // Nor is a failed direct read a zero.
        net.answers["a.node getMultipleAccounts"] = .failure(URLError(.timedOut))
        net.answers["\(SolanaListingNet.publicnode) getMultipleAccounts"] = .failure(URLError(.timedOut))
        shown = try await sync.portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertTrue(shown.tokenBalancesUnavailable)
        XCTAssertTrue(shown.tokenBalances.isEmpty)
    }

    func testTheAccountsHeldBeforeAreRememberedAcrossARestartWithoutAmounts() async throws {
        let suite = "SolanaTokenListingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let net = SolanaListingNet()
        net.hold(Self.token2022, "70000000", program: .token2022, address: Self.otherAccount)
        _ = try await net.sync(book: SolanaTokenAccountBook(userDefaults: defaults))
            .portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertFalse("\(defaults.persistentDomain(forName: suite) ?? [:])".contains("70000000"))

        net.refuseEveryListing()
        let shown = try await net.sync(book: SolanaTokenAccountBook(userDefaults: defaults))
            .portfolioBalances(wallet: net.wallet, network: net.network, rpcURL: nil)
        XCTAssertEqual(net.amounts(shown), [Self.token2022: "70000000"])
        XCTAssertTrue(SolanaTokenAccountBook(userDefaults: defaults).accounts(owner: SolanaListingNet.stranger).isEmpty)
    }

    func testTheBookKeepsAccountsThatHoldSomethingAndNeverSomebodyElses() {
        let book = SolanaTokenAccountBook()
        let many = (0 ..< SolanaTokenAccountBook.maximumAccounts + 20).map {
            SolanaListingNet.parsed("empty\($0)", Self.usdc, "0", .splToken, owner: "me")
        }
        book.save(many + [
            SolanaListingNet.parsed("full", Self.usdc, "3", .splToken, owner: "me"),
            SolanaListingNet.parsed("theirs", Self.usdc, "3", .splToken, owner: "them"),
            SolanaListingNet.parsed("sol", "So11111111111111111111111111111111111111112", "3", .splToken, owner: "me", isNative: true)
        ], owner: "me")
        let kept = book.accounts(owner: "me")
        XCTAssertEqual(kept.count, SolanaTokenAccountBook.maximumAccounts)
        XCTAssertEqual(kept["full"], Self.usdc)
        XCTAssertNil(kept["theirs"])
        XCTAssertNil(kept["sol"])
    }

    // MARK: - Sending while the listing fails

    func testAHeldTokenCanBeSpentWhileNobodyLists() async throws {
        let net = SolanaListingNet()
        net.hold(Self.token2022, "7", program: .token2022)
        net.refuseEveryListing()
        let spendable = try await net.sync().balances(wallet: net.wallet, network: net.network, mint: Self.token2022)
        XCTAssertEqual(net.amounts(spendable), [Self.token2022: "7"], "Read at its associated account, never listed")
        XCTAssertTrue(spendable.tokenBalancesUnavailable)
        do {
            _ = try await net.sync().balances(wallet: net.wallet, network: net.network, mint: Self.nft)
            XCTFail("Nothing was found and nobody listed: that is not a balance of zero")
        } catch {
            XCTAssertNotNil(error)
        }
    }

    func testATokenThatJupiterMayLeaveOutIsLookedForBeforeAPayment() async throws {
        let net = SolanaListingNet()
        net.hold(Self.usdc, "5")
        net.hold(Self.nft, "1")
        net.refuseListing()
        net.answers["moltnode.ag *"] = .error(-32601)
        net.jupiterLeavesOut = [Self.nft]
        let found = try await net.sync().balances(wallet: net.wallet, network: net.network, mint: Self.nft)
        XCTAssertEqual(net.amounts(found)[Self.nft], "1")
        XCTAssertFalse(found.tokenBalancesUnavailable)
        net.close(Self.nft)
        let missing = try await net.sync().balances(wallet: net.wallet, network: net.network, mint: Self.nft)
        XCTAssertNil(net.amounts(missing)[Self.nft])
        XCTAssertTrue(missing.tokenBalancesUnavailable, "It may be in another account")
    }

    func testAPaymentOfSolAsksNobodyForTokens() async throws {
        let net = SolanaListingNet()
        net.refuseEveryListing()
        let balance = try await net.sync().nativeBalance(wallet: net.wallet, network: net.network)
        XCTAssertEqual(balance.amount, "2500000000")
        XCTAssertEqual(net.requests.map(\.method), ["getGenesisHash", "getBalance"])
    }

    func testTheAppUsesTheServicesInTheAgreedOrderAndTheirRecordsApart() throws {
        XCTAssertEqual(MoltNodeTokenListing().endpoint, "https://moltnode.ag/solana")
        XCTAssertEqual(JupiterTokenListing().endpoint, "https://api.jup.ag/ultra/v1/holdings")
        XCTAssertTrue(MoltNodeTokenListing().isComplete)
        XCTAssertFalse(JupiterTokenListing().isComplete)
        XCTAssertFalse(UniversalWalletEndpointHealth.solanaTokenListing === UniversalWalletEndpointHealth.solanaRpc)
        for mint in SolanaTokenListing.appMints {
            XCTAssertEqual(try SolanaRpcRoutes.normalizePublicKey(mint), mint)
        }
    }

    // MARK: - Live, read-only, on request

    /// Set SOLANA_LIVE_CHECK=1 to ask the real services about a public address (Circle's USDC mint authority is not a
    /// wallet of ours). Nothing is signed or broadcast.
    func testLiveServicesNameTheAccountsThatANodeConfirms() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SOLANA_LIVE_CHECK"] == "1", "Only on request")
        let owner = ProcessInfo.processInfo.environment["SOLANA_LIVE_OWNER"] ?? SolanaListingNet.stranger
        let client = try XCTUnwrap(SolanaFailoverRpcClient.mainnet)
        for service in [MoltNodeTokenListing(), JupiterTokenListing()] as [SolanaTokenListingService] {
            let health = UniversalWalletEndpointHealth()
            health.markFailure("nodes")
            let holdings = try await SolanaTokenListing(services: [service], health: health).holdings(
                owner: owner, network: UniversalWalletRegistry.solanaMainnet, client: client, rpcURL: nil
            )
            print("Solana live listing \(service.endpoint): \(holdings.accounts.count) accounts")
            XCTAssertTrue(holdings.accounts.allSatisfy { $0.owner == owner })
        }
    }

    /// The real publicnode reads the tokens of a wallet with more than ten accounts when nothing answers before it.
    /// SOLANA_LIVE_OWNER names a public wallet with that many.
    func testLiveBackupNodeReadsAWalletWithManyTokens() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["SOLANA_LIVE_CHECK"] == "1", "Only on request")
        let owner = try XCTUnwrap(environment["SOLANA_LIVE_OWNER"])
        var found: [Set<String>] = []
        for nodes in [["https://127.0.0.1:9", "https://" + SolanaListingNet.publicnode], ["https://api.mainnet-beta.solana.com"]] {
            let client = try SolanaFailoverRpcClient(
                endpoints: nodes, health: UniversalWalletEndpointHealth(),
                listingHealth: UniversalWalletEndpointHealth(), expectedGenesisHash: UniversalWalletRegistry.solanaMainnet.genesisHash
            )
            let health = UniversalWalletEndpointHealth()
            health.markFailure("nodes")
            let holdings = try await SolanaTokenListing(services: [MoltNodeTokenListing()], health: health).holdings(
                owner: owner, network: UniversalWalletRegistry.solanaMainnet, client: client, rpcURL: nil
            )
            print("Solana live read through \(nodes.last ?? ""): \(holdings.accounts.count) accounts")
            found.append(Set(holdings.accounts.map(\.address)))
        }
        XCTAssertGreaterThan(found[0].count, 10)
        XCTAssertEqual(found[0], found[1])
    }

    static let usdc = "EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v"
    static let usdt = "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"
    static let token2022 = "2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo"
    static let nft = "HeLp6NuQkmYB4pYWo2zYs22mESHXPQYzXbB8n4V98jwC"
    private static let otherAccount = "7Np41oeYqPefeNQEHSv1UDhYrehxin3NStELsSKCT4K2"

    /// Valid addresses that nobody uses: each is derived from the one before.
    private static func addresses(_ count: Int) throws -> [String] {
        var addresses: [String] = []
        for _ in 0 ..< count {
            try addresses.append(SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
                walletAddress: SolanaListingNet.stranger, mintAddress: addresses.last ?? usdc, tokenProgram: .splToken
            ))
        }
        return addresses
    }

    /// The amounts the wallet then holds, by mint.
    private static func holdManyTokens(_ net: SolanaListingNet, count: Int) throws -> [String: String] {
        var held: [String: String] = [:]
        for (index, mint) in try addresses(count).enumerated() {
            held[mint] = "\(index + 1)"
            net.hold(mint, "\(index + 1)")
        }
        return held
    }
}

/// Two nodes, MoltNode and Jupiter over one true state of the chain. Any of them can fail or lie.
final class SolanaListingNet: UniversalWalletHTTPTransport {
    enum Answer {
        case failure(Error)
        case error(Int)
        case raw(String)
        case result(Any)
        /// The true list with an account of somebody else in it.
        case foreignAccount
    }

    /// What a listing service adds to its list.
    enum Lie {
        case foreign
        case missing
        case wallet
        case malformed
    }

    struct Request {
        let host: String
        let method: String
        let timeout: TimeInterval
        /// How many accounts a `getMultipleAccounts` names; zero otherwise.
        let accounts: Int
    }

    /// The app's second mainnet node. It takes at most ten accounts in one `getMultipleAccounts`, here as well.
    static let publicnode = "solana-rpc.publicnode.com"
    /// Its answer to more, as recorded on 2026-12-31. It comes with HTTP 403.
    static let publicnodeRefusal = #"{"jsonrpc":"2.0","error":{"code":-32602,"message":"A maximum of 10 accounts is allowed. "# +
        #"No limit on a dedicated node: https://www.allnodes.com/sol/host/full-node"},"id":1}"#
    static let stranger = "9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM"
    static let strangersAccount = "4Desus4e9nuCQLgzwnHf87NijwBTi4xJmPg7EzBNkeVE"

    let wallet = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    let network: UniversalWalletRegistry.SolanaNetwork
    let start = Date(timeIntervalSince1970: 1_798_000_000)
    lazy var now = start
    var genesis: String
    var nodes = ["a.node", SolanaListingNet.publicnode]
    /// By "host method" or "host *".
    var answers: [String: Answer] = [:]
    /// The number of `getMultipleAccounts` a host answers before it goes down.
    var accountReadsLeft: [String: Int] = [:]
    var jupiterLeavesOut: Set<String> = []
    var lie: Lie?
    private(set) var requests: [Request] = []
    private var accounts: [String: SolanaParsedTokenAccount] = [:]
    private lazy var health = UniversalWalletEndpointHealth(now: { self.now })
    private lazy var listingHealth = UniversalWalletEndpointHealth(now: { self.now })

    init(network: UniversalWalletRegistry.SolanaNetwork = UniversalWalletRegistry.solanaMainnet) {
        self.network = network
        genesis = network.genesisHash
        accounts[Self.strangersAccount] = Self.parsed(
            Self.strangersAccount, SolanaTokenListingTests.usdc, "99", .splToken, owner: Self.stranger
        )
    }

    func client() throws -> SolanaFailoverRpcClient {
        try SolanaFailoverRpcClient(
            endpoints: nodes.map { "https://" + $0 }, transport: self, health: health,
            listingHealth: listingHealth, expectedGenesisHash: network.genesisHash
        )
    }

    func sync(book: SolanaTokenAccountBook = SolanaTokenAccountBook()) throws -> SolanaRpcBalanceSync {
        try SolanaRpcBalanceSync(
            rpcClient: client(),
            listing: SolanaTokenListing(
                services: [MoltNodeTokenListing(), JupiterTokenListing()], transport: self, health: listingHealth,
                book: book, now: { self.now }
            )
        )
    }

    func hold(_ mint: String, _ amount: String, program: SolanaTokenProgram = .splToken, address: String? = nil) {
        let known = accounts.values.first { $0.mint == mint && $0.owner == wallet }?.address
        let account = address ?? known ?? (try? SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
            walletAddress: wallet, mintAddress: mint, tokenProgram: program
        )) ?? ""
        accounts[account] = Self.parsed(account, mint, amount, program, owner: wallet)
    }

    func close(_ mint: String) {
        accounts = accounts.filter { $0.value.mint != mint || $0.value.owner != wallet }
    }

    func refuseListing() {
        answers["a.node getTokenAccountsByOwner"] = .failure(UniversalWalletHTTPTransportError.httpStatusCode(403, Data()))
        answers["\(Self.publicnode) getTokenAccountsByOwner"] = .error(-32010)
    }

    func refuseEveryListing() {
        refuseListing()
        answers["moltnode.ag *"] = .failure(URLError(.cannotConnectToHost))
        answers["api.jup.ag *"] = .failure(URLError(.timedOut))
    }

    func count(_ host: String, _ method: String? = nil) -> Int {
        requests.filter { $0.host == host && (method == nil || $0.method == method) }.count
    }

    func amounts(_ result: SolanaBalanceSyncResult) -> [String: String] {
        Dictionary(result.tokenBalances.map { ($0.assetId, $0.amount) }, uniquingKeysWith: { "\($0)+\($1)" })
    }

    static func parsed(
        _ address: String, _ mint: String, _ amount: String, _ program: SolanaTokenProgram, owner: String, isNative: Bool = false
    ) -> SolanaParsedTokenAccount {
        SolanaParsedTokenAccount(
            address: address, mint: mint, owner: owner, amount: amount, decimals: 6, uiAmountString: nil,
            programId: program.programAddress, program: program == .splToken ? "spl-token" : "spl-token-2022",
            state: "initialized", isNative: isNative
        )
    }

    func perform(_ request: URLRequest) async throws -> Data {
        let url = try XCTUnwrap(request.url), host = url.host ?? ""
        let body = try request.httpBody.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        let method = body?["method"] as? String ?? "holdings"
        let params = body?["params"] as? [Any] ?? []
        let named = method == "getMultipleAccounts" ? (params.first as? [String])?.count ?? 0 : 0
        requests.append(Request(host: host, method: method, timeout: request.timeoutInterval, accounts: named))
        XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
        let id = body?["id"] ?? 0
        func envelope(_ part: [String: Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject: part.merging(["jsonrpc": "2.0", "id": id]) { $1 })
        }
        var addsForeign = false
        switch answers["\(host) \(method)"] ?? answers["\(host) *"] {
        case let .failure(error): throw error
        case let .error(code): return try envelope(["error": ["code": code, "message": "refused"]])
        case let .raw(text): return Data(text.utf8)
        case let .result(value): return try envelope(["result": value])
        case .foreignAccount: addsForeign = true
        case nil: break
        }
        if host == "api.jup.ag" {
            XCTAssertEqual(url.absoluteString, "https://api.jup.ag/ultra/v1/holdings/" + wallet)
            return try JSONSerialization.data(withJSONObject: ["amount": "0", "tokens": jupiterTokens()])
        }
        if host == "moltnode.ag" { XCTAssertEqual(url.path, "/solana") }
        if host == Self.publicnode, named > 10 {
            throw UniversalWalletHTTPTransportError.httpStatusCode(403, Data(Self.publicnodeRefusal.utf8))
        }
        if named > 0, let left = accountReadsLeft[host] {
            guard left > 0 else { throw URLError(.timedOut) }
            accountReadsLeft[host] = left - 1
        }
        switch method {
        case "getGenesisHash":
            return try envelope(["result": genesis])
        case "getBalance":
            return try envelope(["result": ["context": ["slot": 9], "value": 2_500_000_000]])
        case "getTokenAccountsByOwner":
            let program = (params[1] as? [String: Any])?["programId"] as? String
            var rows = accounts.values.filter { $0.programId == program && ($0.owner == wallet || addsForeign) }
                .sorted { $0.address < $1.address }
                .map { ["pubkey": $0.address, "account": host == "moltnode.ag" ? [:] : Self.row($0)] as [String: Any] }
            if host == "moltnode.ag", let extra = lieAddress { rows.append(["pubkey": extra, "account": [String: Any]()]) }
            return try envelope(["result": ["context": ["slot": 9], "value": rows]])
        case "getMultipleAccounts":
            let isRaw = (params.last as? [String: Any])?["encoding"] as? String == "base64"
            let rows = try XCTUnwrap(params.first as? [String]).enumerated().map { index, address -> Any in
                if isRaw { return Self.rawRow(index == 0 ? 82 : 165) }
                if address == Self.stranger {
                    return ["owner": "11111111111111111111111111111111", "lamports": 1, "executable": false, "data": ["", "base64"]]
                }
                return accounts[address].map(Self.row) ?? NSNull()
            }
            return try envelope(["result": ["context": ["slot": 9], "value": rows]])
        default:
            XCTFail("Unexpected request \(host) \(method)")
            throw URLError(.unsupportedURL)
        }
    }

    private var lieAddress: String? {
        switch lie {
        case .foreign: return Self.strangersAccount
        case .missing: return "3Mc6vR8ZuxJ7S6oRAQJ8rvxk8nBBWqfnXWDE6QvzgSkd"
        case .wallet: return Self.stranger
        case .malformed: return "0OIl"
        case nil: return nil
        }
    }

    private func jupiterTokens() -> [String: Any] {
        var tokens: [String: [[String: Any]]] = [:]
        for account in accounts.values where account.owner == wallet && !jupiterLeavesOut.contains(account.mint) {
            // Its amounts are wrong on purpose: only the address counts.
            tokens[account.mint, default: []].append(["account": account.address, "amount": "123", "programId": account.programId])
        }
        if let lieAddress { tokens["lie"] = [["account": lieAddress, "amount": "5", "programId": ""]] }
        return tokens
    }

    private static func rawRow(_ size: Int) -> [String: Any] {
        [
            "owner": SolanaTokenProgram.splToken.programAddress, "lamports": 2_039_280, "executable": false, "space": size,
            "data": [Data(count: size).base64EncodedString(), "base64"]
        ]
    }

    private static func row(_ account: SolanaParsedTokenAccount) -> [String: Any] {
        [
            "owner": account.programId, "lamports": 2_039_280, "executable": false,
            "data": [
                "program": account.program, "space": 165,
                "parsed": [
                    "type": "account",
                    "info": [
                        "mint": account.mint, "owner": account.owner, "state": account.state, "isNative": account.isNative,
                        "tokenAmount": ["amount": account.amount, "decimals": account.decimals, "uiAmountString": "0"]
                    ]
                ] as [String: Any]
            ] as [String: Any]
        ]
    }
}
