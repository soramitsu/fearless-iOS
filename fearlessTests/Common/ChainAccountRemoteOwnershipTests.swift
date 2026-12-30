import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ChainAccountRemoteOwnershipTests: XCTestCase {
    func testCurrentUniversalBalanceStillDelivers() async {
        let remote = ChainAccountRemoteProbe(); defer { remote.gate.finish() }
        let fixture = makeFixture(remote)
        let entered = expectation(description: "Remote current lookup entered")
        remote.gate.onRequest = { if $0 == 0 { entered.fulfill() } }
        fixture.start(); await fulfillment(of: [entered], timeout: 1)
        let delivered = expectation(description: "Current remote success")
        fixture.output.onInfo = { delivered.fulfill() }
        remote.gate.resolve(0, .success(AccountInfo(ethBalance: 987)))
        await fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(fixture.output.infos.last?.info?.data.sendAvailable, 987)
        XCTAssertEqual(fixture.output.minimums.count, 1)
    }

    func testCurrentUniversalFailureSettlesUnavailableBalance() async {
        let remote = ChainAccountRemoteProbe(); defer { remote.gate.finish() }
        let fixture = makeFixture(remote)
        let entered = expectation(description: "Remote current lookup entered")
        remote.gate.onRequest = { if $0 == 0 { entered.fulfill() } }
        fixture.start(); await fulfillment(of: [entered], timeout: 1)
        let delivered = expectation(description: "Current remote error")
        fixture.output.onInfo = { delivered.fulfill() }
        remote.gate.resolve(0, .failure(URLError(.timedOut)))
        await fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(fixture.output.infos.count, 1)
        XCTAssertNil(fixture.output.infos.last?.info)
    }

    func testSameWalletRefreshRejectsOldUniversalSuccess() async {
        await verifyOld(.success(AccountInfo(ethBalance: 987)))
    }

    func testSameWalletRefreshRejectsOldUniversalFailure() async { await verifyOld(.failure(URLError(.timedOut))) }

    func testUniversalZeroDeliveryStopsAfterReentrantReplacement() async {
        let replaced = expectation(description: "First balance locks triggered the replacement")
        let remote = ChainAccountRemoteProbe(); defer { remote.gate.finish() }
        let fixture = makeFixture(remote)
        fixture.output.onLocks = { _ in
            fixture.output.onLocks = nil
            fixture.interactor.chainAsset = SendPresenterFixture.chainAsset(
                chainId: "replacement-native", symbol: "TOK", precision: 2
            )
            fixture.dependencies.available = false
            fixture.select(AccountGenerator.generateMetaAccount())
            replaced.fulfill()
        }
        fixture.start()
        await fulfillment(of: [replaced], timeout: 2)
        XCTAssertEqual(fixture.output.locks.count, 1)
        XCTAssertTrue(fixture.output.frozen.isEmpty)
        XCTAssertTrue(fixture.output.minimums.isEmpty)
    }

    private func verifyOld(_ result: Result<AccountInfo?, Error>) async {
        let remote = ChainAccountRemoteProbe(); defer { remote.gate.finish() }
        let fixture = makeFixture(remote)
        let entered = expectation(description: "Remote old lookup entered")
        remote.gate.onRequest = { if $0 == 0 { entered.fulfill() } }
        fixture.start(); await fulfillment(of: [entered], timeout: 1)
        fixture.interactor.processChainsUpdated(event: ChainsUpdatedEvent(updatedChains: [fixture.asset.chain]))
        let delivered = expectation(description: "Old remote result rejected")
        delivered.isInverted = true
        fixture.output.onInfo = { delivered.fulfill() }
        remote.gate.resolve(0, result)
        await fulfillment(of: [delivered], timeout: 0.1)
        XCTAssertTrue(fixture.output.infos.isEmpty)
    }

    private func makeFixture(_ remote: ChainAccountRemoteProbe) -> ChainAccountDataFixture {
        let asset = SendPresenterFixture.chainAsset(
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            symbol: "SOL",
            precision: 9
        )
        let account = ChainAccountModel(
            chainId: asset.chain.chainId,
            accountId: Data(repeating: 7, count: 32),
            publicKey: Data(repeating: 7, count: 32),
            cryptoType: CryptoType.ed25519.rawValue,
            ethereumBased: false
        )
        let wallet = AccountGenerator.generateMetaAccount(with: [account])
        return ChainAccountDataFixture(wallet: wallet, asset: asset, remote: remote)
    }
}
