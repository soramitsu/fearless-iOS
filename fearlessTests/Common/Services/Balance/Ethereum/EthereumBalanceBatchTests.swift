import XCTest
import Web3
import SSFModels
@testable import fearless

@MainActor
final class EthereumBalanceBatchTests: EthereumBalanceTestCase {
    func testEmptyBatchReturnsEmptyWithoutRpc() async throws {
        let context = fixture()
        let result = try await context.service.fetch(for: [], wallet: EthereumBalanceFixture.wallet())
        XCTAssertTrue(result.isEmpty)
        XCTAssertTrue(context.registry.requests.isEmpty)
    }

    func testBatchFiltersSubstrateAssetsBeforeRequestingConnections() async throws {
        let context = fixture()
        let evm = EthereumBalanceFixture.asset()
        let substrate = EthereumBalanceFixture.asset(chainId: "substrate", ethereum: false)
        let result = try await context.service.fetch(for: [evm, substrate], wallet: EthereumBalanceFixture.wallet())
        XCTAssertEqual(Set(result.keys), [evm])
        XCTAssertEqual(result[evm]??.data.free, 42)
        XCTAssertEqual(context.registry.requests, ["1"])
    }

    func testNativeAndTokenBatchPreservesSeparateAssetResults() async throws {
        let context = fixture()
        let native = EthereumBalanceFixture.asset()
        let token = EthereumBalanceFixture.asset(.erc20)
        context.provider.reply("eth_call", with: .success(EthereumBalanceFixture.encodedToken(901)))
        let result = try await context.service.fetch(for: [native, token], wallet: EthereumBalanceFixture.wallet())
        XCTAssertEqual(Set(result.keys), [native, token])
        XCTAssertEqual(result[native]??.data.free, 42)
        XCTAssertEqual(result[token]??.data.free, 901)
        XCTAssertEqual(Set(context.provider.requests.map(\.method)), ["eth_getBalance", "eth_call"])
    }

    func testDedicatedChainAccountOverridesWalletRootAddress() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset(chainId: "56")
        let wallet = EthereumBalanceFixture.wallet(chainAccounts: [EthereumBalanceFixture.dedicated()])
        let result = try await context.service.fetch(for: [asset], wallet: wallet)
        XCTAssertEqual(result[asset]??.data.free, 42)
        XCTAssertEqual(context.provider.requests.first?.params as? [String], [
            "0x" + String(repeating: "22", count: 20), "latest"
        ])
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.first?.identifier, try EthereumBalanceFixture.localKey(
            "native:56:" + String(repeating: "22", count: 20)
        ))
    }

    func testDedicatedAccountDoesNotReplaceRootForAnotherChain() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        let wallet = EthereumBalanceFixture.wallet(chainAccounts: [EthereumBalanceFixture.dedicated()])
        _ = try await context.service.fetch(for: [asset], wallet: wallet)
        XCTAssertEqual(context.provider.requests.first?.params as? [String], [
            "0x" + String(repeating: "11", count: 20), "latest"
        ])
    }

    func testWalletWithoutEthereumAccountDoesNotQueryOrCache() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset()
        let result = try await context.service.fetch(for: [asset], wallet: EthereumBalanceFixture.wallet(account: nil))
        XCTAssertTrue(result.keys.contains(asset))
        XCTAssertNil(result[asset] ?? nil)
        XCTAssertTrue(context.provider.requests.isEmpty)
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testUnsupportedBatchAssetIsExplicitlyMissingWithoutRpc() async throws {
        let context = fixture()
        let asset = EthereumBalanceFixture.asset(nil)
        let result = try await context.service.fetch(for: [asset], wallet: EthereumBalanceFixture.wallet())
        XCTAssertTrue(result.keys.contains(asset))
        XCTAssertNil(result[asset] ?? nil)
        XCTAssertTrue(context.registry.requests.isEmpty)
    }

    func testFailedTokenReadLeavesOnlyTheSuccessfulNativeBalanceInTheBatchAndCache() async throws {
        let context = fixture()
        let native = EthereumBalanceFixture.asset()
        let token = EthereumBalanceFixture.asset(.erc20)
        context.provider.reply("eth_call", with: .failure(EthereumBalanceProbeError.rpc("batch token")))
        let balances = try await context.service.fetch(for: [native, token], wallet: EthereumBalanceFixture.wallet())
        XCTAssertEqual(Set(balances.keys), [native])
        XCTAssertEqual(balances[native]??.data.free, 42)
        await context.operations.drain()
        let persisted = try context.decodedRows()
        XCTAssertEqual(persisted.map { $0.1.data.free }, [42])
    }

    func testUniqueKeyWrapperUsesRootAndDedicatedAccountIdentities() async throws {
        let context = fixture()
        let first = EthereumBalanceFixture.asset()
        let second = EthereumBalanceFixture.asset(chainId: "56")
        let wallet = EthereumBalanceFixture.wallet(chainAccounts: [EthereumBalanceFixture.dedicated()])
        let result = try await context.service.fetchByUniqKey(for: [first, second], wallet: wallet)
        XCTAssertEqual(Set(result.keys), [
            "native:1:" + String(repeating: "11", count: 20),
            "native:56:" + String(repeating: "22", count: 20)
        ])
        XCTAssertTrue(result.values.allSatisfy { $0?.data.free == 42 })
    }

    func testUniqueKeyWrapperDoesNotInventIdentityForMissingAccount() async throws {
        let context = fixture()
        let result = try await context.service.fetchByUniqKey(
            for: [EthereumBalanceFixture.asset()], wallet: EthereumBalanceFixture.wallet(account: nil)
        )
        XCTAssertTrue(result.isEmpty)
        XCTAssertTrue(context.provider.requests.isEmpty)
    }
}
