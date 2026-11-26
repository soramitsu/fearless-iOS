import Foundation
import LocalAuthentication
import SSFUtils
import WalletCore
import XCTest
@testable import WalletEngine

/// Keychain fallbacks, configuration defaults, activity bookkeeping, price
/// and history failures, and Asset Hub token balances.
final class CovM3EngineEdgeTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("covm3-\(UUID().uuidString)")
    private let polkadotAddress = "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur"

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func stubbedNetwork() -> (EngineStore, NetworkServices) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let store = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "covm3.\(UUID().uuidString)", urlSession: session))
        return (store, NetworkServices(store: store, session: session))
    }

    private func message(_ error: Error?) -> String? {
        if case let .network(text)? = error as? WalletError { return text }
        if case let .transferRejected(text)? = error as? WalletError { return text }
        return nil
    }

    // MARK: Touch ID key without Touch ID access

    func testAKeyThatWasNeverSavedIsNeverReportedOrRead() throws {
        // A unique service, so no item of the app can ever match. Nothing is
        // written to the keychain and the context may never show UI.
        let key = BiometricKey(service: "covm3.biometric.\(UUID().uuidString)", account: "vault")
        switch key.availability() {
        case .enabled:
            XCTFail("a key that was never saved is reported as enabled")
        case .available:
            break // Touch ID is enrolled and the protected keychain answers: the key can be enrolled.
        case let .unavailable(reason):
            XCTAssertTrue(
                ["Touch ID is unavailable on this Mac.", "This build lacks the protected keychain entitlement.", "The protected keychain is unavailable."].contains(reason),
                reason
            )
        }
        let context = LAContext()
        context.interactionNotAllowed = true
        XCTAssertThrowsError(try key.read(reason: "Unlock Fearless", context: context)) { error in
            XCTAssertEqual(error as? WalletError, .biometricsUnavailable)
        }
        XCTAssertEqual(context.localizedReason, "Unlock Fearless")
        XCTAssertEqual(context.localizedFallbackTitle, "", "no password fallback button")
        XCTAssertNoThrow(try key.remove(allowMissingEntitlement: true), "removing a missing key is not an error")
    }

    // MARK: Configuration

    func testTheDefaultConfigurationKeepsNothingAndUsesTheAppFolder() {
        let configuration = WalletEngineConfiguration.default
        XCTAssertTrue(configuration.storageDirectory.path.hasSuffix("Library/Application Support/Fearless"))
        XCTAssertEqual(configuration.keychainService, "jp.co.soramitsu.fearlesswallet.mac")
        let session = configuration.urlSession.configuration
        XCTAssertNil(session.httpCookieStorage)
        XCTAssertFalse(session.httpShouldSetCookies)
        XCTAssertNil(session.urlCache)
        XCTAssertEqual(session.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(session.timeoutIntervalForRequest, 15)
        XCTAssertEqual(session.timeoutIntervalForResource, 20)
        XCTAssertEqual(configuration.directoryURL.path, configuration.storageDirectory.standardizedFileURL.path)
    }

    // MARK: Activity bookkeeping

    func testASignedTransferIsRecordedOnceUnlessItFailed() async throws {
        let (store, _) = stubbedNetwork()
        let chain = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot" }).id
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: polkadotAddress, evmAddress: nil))
        func item(_ status: ActivityStatus) throws -> ActivityItem {
            try ActivityItem(
                id: "\(chain.rawValue)/0x77", walletID: wallet.id, assetID: .native(chain), direction: .outgoing,
                counterparty: nil, amount: XCTUnwrap(TokenAmount(units: "5", decimals: 10)), fee: nil,
                timestamp: Date(timeIntervalSince1970: 1), status: status, hash: "0x77", explorerURL: nil
            )
        }
        try await store.record(item(.pending))
        do { try await store.record(item(.pending)); XCTFail("A pending transfer was recorded twice") }
        catch { XCTAssertEqual(message(error), "This signed transaction is already in Activity.") }
        _ = try await store.update(item(.pending), status: .failed, actualFee: nil)
        try await store.record(item(.pending))
        let items = try await store.localActivity(wallet.id)
        XCTAssertEqual(items.count, 1, "a failed attempt is replaced by its retry")
        XCTAssertEqual(items.first?.status, .pending)
    }

    func testHistoryIndexersThatAreMissingOrDownAreReportedPerNetwork() async throws {
        let (store, network) = stubbedNetwork()
        let polkadot = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot" })
        let assetHub = try XCTUnwrap(Catalog.networks.first { $0.name == "Polkadot Asset Hub" })
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: polkadotAddress, evmAddress: nil))
        EngineStubURLProtocol.install { _ in EngineStubURLProtocol.Response(status: 502, body: ["errors": ["down"]]) }
        let page = try await network.activity(of: wallet.id, assets: [.native(polkadot.id), .native(assetHub.id)])
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertEqual(page.unavailable[polkadot.id], WalletError.network("The history indexer is unavailable.").localizedDescription)
        // The engine does not read the Asset Hub's giantsquid feed: asking again would fail the same way.
        XCTAssertNil(page.unavailable[assetHub.id])
        XCTAssertEqual(page.localOnly, [assetHub.id])
    }

    // MARK: Prices

    func testPriceFeedsThatFailAreReported() async throws {
        let (_, network) = stubbedNetwork()
        EngineStubURLProtocol.install { _ in EngineStubURLProtocol.Response(status: 503, body: ["error": "busy"]) }
        do { _ = try await network.prices(for: ["polkadot"], in: .eur); XCTFail("A failed feed returned prices") }
        catch { XCTAssertEqual(message(error), "Price feed unavailable.") }

        // In dollars the on-chain oracle is asked next; it answers for another network.
        EngineStubURLProtocol.install { request in
            if request.url?.host == "api.coingecko.com" {
                return EngineStubURLProtocol.Response(status: 503, body: ["error": "busy"])
            }
            return ["jsonrpc": "2.0", "id": 1, "result": "0x2"]
        }
        do { _ = try await network.prices(for: ["polkadot", "ethereum"], in: .usd); XCTFail("No source had a price") }
        catch { XCTAssertEqual(message(error), "No requested prices are available.") }
    }

    // MARK: Asset Hub tokens

    func testAnAssetHubTokenBalanceCountsFreezesAndHolds() async throws {
        struct Restrictions: Decodable {
            struct Row: Decodable { let positive: Entry }
            struct Entry: Decodable { let key, value: String }
            let rows: [Row]
            let restricted: [String: Entry]
        }
        let fixture = try JSONDecoder().decode(Restrictions.self, from: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "asset-restrictions", withExtension: "json"))))
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.file.contains("polkadot-asset-hub") })
        let chain = ChainID(snapshot.genesis)
        // Storage maps are told apart by their pallet and item prefix.
        func prefix(_ key: String) -> String { String(key.prefix(66)) }
        let asset = try XCTUnwrap(fixture.restricted["asset"]), account = try XCTUnwrap(fixture.restricted["account"])
        let values = [
            prefix(asset.key): asset.value,
            prefix(account.key): account.value,
            prefix(fixture.rows[0].positive.key): fixture.rows[0].positive.value,
            prefix(fixture.rows[1].positive.key): fixture.rows[1].positive.value
        ]
        XCTAssertEqual(values.count, 4)
        var missingDetails = false
        let (store, network) = stubbedNetwork()
        let listed = await network.nodes(for: chain)
        let https = try XCTUnwrap(listed.first { $0.url.scheme == "https" })
        await network.selectNode(https, for: chain)
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let params = body["params"] as? [Any] ?? []
            let result: Any
            switch body["method"] as? String {
            case "chain_getBlockHash": result = "0x" + snapshot.genesis
            case "chain_getFinalizedHead": result = "0x" + String(repeating: "01", count: 32)
            case "state_getRuntimeVersion": result = ["specVersion": snapshot.specVersion, "transactionVersion": snapshot.transactionVersion]
            case "state_getStorageHash": result = snapshot.codeHash
            case "state_getStorage":
                let key = prefix(params.first as? String ?? "")
                if missingDetails, key == prefix(asset.key) { result = NSNull() } else { result = values[key] ?? NSNull() }
            default: throw URLError(.unsupportedURL)
            }
            return ["jsonrpc": "2.0", "id": 1, "result": result]
        }
        let wallet = try await store.addWallet(name: "Watch", source: .watchOnly(substrateAddress: polkadotAddress, evmAddress: nil))
        let usdc = AssetID(chainID: chain, key: "asset:1337")
        let balances = await network.balances(of: wallet.id, assets: [usdc])
        let balance = try XCTUnwrap(balances[usdc]).get()
        XCTAssertEqual(balance.total.units, "3468590000")
        XCTAssertEqual(balance.transferable.units, "0", "frozen and held funds cannot move")
        XCTAssertEqual(balance.locked.units, "3468590000")

        missingDetails = true
        let missing = await network.balances(of: wallet.id, assets: [usdc])
        XCTAssertThrowsError(try XCTUnwrap(missing[usdc]).get()) { error in
            XCTAssertEqual(error as? WalletError, .unsupportedAsset, "an asset without details is not a token")
        }
    }

    // MARK: Runtimes without a bundled snapshot

    func testAnUnknownRuntimeIsLoadedOnceFromTheNodeAndBadVersionsAreRefused() async throws {
        let snapshot = try XCTUnwrap(MetadataSnapshot.all.first { $0.file.contains("polkadot-asset-hub") })
        let chain = ChainID(snapshot.genesis)
        let compressed = try XCTUnwrap(NSData(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "asset-hub.scale", withExtension: "deflate"))))
        let metadata = try compressed.decompressed(using: .zlib) as Data
        let hex = metadata.toHex(includePrefix: true)
        let lock = NSLock()
        var version: Any = ["specVersion": 9_999_999, "transactionVersion": 15]
        var metadataReply: Any = hex
        var metadataReads = 0
        let (_, network) = stubbedNetwork()
        let listed = await network.nodes(for: chain)
        let https = try XCTUnwrap(listed.first { $0.url.scheme == "https" })
        await network.selectNode(https, for: chain)
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let result: Any
            switch body["method"] as? String {
            case "chain_getBlockHash": result = "0x" + snapshot.genesis
            case "state_getRuntimeVersion": result = lock.withLock { version }
            case "state_getMetadata":
                lock.withLock { metadataReads += 1 }
                Thread.sleep(forTimeInterval: 0.4)
                result = lock.withLock { metadataReply }
            default: throw URLError(.unsupportedURL)
            }
            return ["jsonrpc": "2.0", "id": 1, "result": result]
        }
        let block = "0x" + String(repeating: "01", count: 32)
        async let first = network.runtime(chain, block: block)
        async let second = network.runtime(chain, block: block)
        let (a, b) = try await (first, second)
        XCTAssertEqual(a.spec, 9_999_999)
        XCTAssertEqual(b.spec, 9_999_999)
        XCTAssertEqual(lock.withLock { metadataReads }, 1, "concurrent callers share one metadata download")
        let cached = try await network.runtime(chain, block: block)
        XCTAssertEqual(cached.transaction, 15)
        XCTAssertEqual(lock.withLock { metadataReads }, 1, "a loaded runtime is kept")

        lock.withLock {
            version = ["specVersion": 9_999_998, "transactionVersion": 15]
            metadataReply = NSNull()
        }
        do { _ = try await network.runtime(chain, block: block); XCTFail("A runtime without metadata was built") }
        catch { XCTAssertEqual(message(error), "Runtime metadata unavailable.") }

        lock.withLock { version = ["specVersion": "new"] }
        do { _ = try await network.runtime(chain, block: block); XCTFail("A malformed version was accepted") }
        catch { XCTAssertEqual(message(error), "Invalid runtime version.") }
    }

    // MARK: Directory lease

    func testAWalletDirectoryLockedElsewhereIsRefusedUntilReleased() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let unsynced = DirectoryLease.shared(for: directory.appendingPathComponent("never-opened"))
        XCTAssertThrowsError(try unsynced.sync()) { error in
            XCTAssertEqual(error as? WalletError, .storage("Could not synchronize the wallet directory."))
        }
        let held = open(directory.path, O_DIRECTORY | O_RDONLY)
        XCTAssertGreaterThanOrEqual(held, 0)
        XCTAssertEqual(flock(held, LOCK_EX | LOCK_NB), 0)
        let files = EngineFiles(directory: directory)
        XCTAssertThrowsError(try files.write(["covm3"], "probe.json")) { error in
            XCTAssertEqual(error as? WalletError, .storage("The wallet directory is open in another process."))
        }
        flock(held, LOCK_UN)
        close(held)
        try files.write(["covm3"], "probe.json")
        XCTAssertEqual(try files.read([String].self, "probe.json"), ["covm3"])
    }

    // MARK: Damaged vault files

    func testADamagedVaultOrJournalLeavesTheVaultLockedAndRefusesUnlock() async throws {
        let password = "Published-Test-Password2026"
        let (store, _) = stubbedNetwork()
        try await store.initialize(password: password)
        let vaultURL = directory.appendingPathComponent("vault.json")
        let original = try Data(contentsOf: vaultURL)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])

        document["version"] = 9
        try JSONSerialization.data(withJSONObject: document).write(to: vaultURL)
        let reopened = EngineStore(configuration: .init(storageDirectory: directory, keychainService: "covm3.\(UUID().uuidString)", urlSession: .shared))
        let damagedState = await reopened.state()
        XCTAssertEqual(damagedState, .locked, "a damaged vault is never offered as new")
        do { try await reopened.unlock(.password(password)); XCTFail("A damaged vault unlocked") }
        catch { XCTAssertEqual(error as? WalletError, .storage("Unrecognized or damaged vault.")) }

        try original.write(to: vaultURL)
        document["version"] = 3
        let journal: [String: Any] = ["vault": document]
        try JSONSerialization.data(withJSONObject: journal).write(to: directory.appendingPathComponent("wallet-update.json"))
        let journalState = await reopened.state()
        XCTAssertEqual(journalState, .locked)
        do { try await reopened.unlock(.password(password)); XCTFail("An unknown journal was replayed") }
        catch { XCTAssertEqual(error as? WalletError, .storage("Unrecognized wallet journal.")) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("wallet-update.json").path), "the journal is kept for recovery")
    }
}
