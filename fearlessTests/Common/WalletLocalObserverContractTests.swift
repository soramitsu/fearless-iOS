import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class WalletLocalObserverContractTests: XCTestCase {
    func testFactoryReceivesExactAccountAndChainAsset() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self)
        XCTAssertEqual(fixture.factory.requests.count, 1)
        XCTAssertEqual(fixture.factory.requests.first?.0, WalletLocalSubscriptionFixture.account)
        XCTAssertEqual(fixture.factory.requests.first?.1.chainAssetId, fixture.asset.chainAssetId)
        XCTAssertEqual(fixture.subscriber.events.count, 1)
        XCTAssertNil(try fixture.subscriber.events.last?.result.get())
    }

    func testNotifyOnlyWhenUpdatedSuppressesInitialEmptySnapshot() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self, notifyJustWhenUpdated: true)
        XCTAssertTrue(fixture.subscriber.events.isEmpty)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.normal))])
        XCTAssertEqual(fixture.subscriber.events.count, 1)
        XCTAssertEqual(try fixture.subscriber.events.last?.result.get()?.data.free, 1000)
    }

    func testNotifyOnlyWhenUpdatedSuppressesInitialStoredSnapshot() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        fixture.factory.repository.items = [try fixture.data(fixture.normal)]
        try fixture.subscribe(self, notifyJustWhenUpdated: true)
        XCTAssertTrue(fixture.subscriber.events.isEmpty)
    }

    func testNormalObserverReceivesInitialStoredSnapshot() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        fixture.factory.repository.items = [try fixture.data(fixture.normal)]
        try fixture.subscribe(self)
        XCTAssertEqual(fixture.subscriber.events.count, 1)
        XCTAssertEqual(try fixture.subscriber.events.last?.result.get()?.data.free, 1000)
    }

    func testInitialRepositoryFailureKeepsErrorAndRequestedIdentity() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        let failure = NSError(domain: "wallet-local-initial", code: 31)
        fixture.factory.repository.failure = failure
        let delivered = expectation(description: "Initial repository failure is reported")
        fixture.subscriber.onEvent = { delivered.fulfill() }
        XCTAssertNotNil(fixture.subscriber.subscribeToAccountInfoProvider(
            for: WalletLocalSubscriptionFixture.account, chainAsset: fixture.asset, notifyJustWhenUpdated: false
        ))
        wait(for: [delivered], timeout: 2)
        let event = try XCTUnwrap(fixture.subscriber.events.last)
        guard case let .failure(error) = event.result else { return XCTFail("Expected repository failure") }
        XCTAssertEqual(error as NSError, failure)
        XCTAssertEqual(event.accountId, WalletLocalSubscriptionFixture.account)
        XCTAssertEqual(event.asset.chainAssetId, fixture.asset.chainAssetId)
    }

    func testProviderFactoryFailureReturnsNilWithoutDelivery() throws {
        let fixture = try WalletLocalSubscriptionFixture()
        fixture.factory.providerFailure = NSError(domain: "wallet-local-provider", code: 32)
        XCTAssertNil(fixture.subscriber.subscribeToAccountInfoProvider(
            for: WalletLocalSubscriptionFixture.account, chainAsset: fixture.asset, notifyJustWhenUpdated: false
        ))
        XCTAssertEqual(fixture.factory.requests.count, 1)
        XCTAssertTrue(fixture.subscriber.events.isEmpty)
    }

    func testLatestStorageChangeWinsWithoutMultiplePublications() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self)
        let old = AccountInfo(ethBalance: 15)
        let latest = AccountInfo(ethBalance: 27)
        fixture.emit(self, [
            .insert(newItem: AccountInfoStorageWrapper(identifier: "row", data: try JSONEncoder().encode(old))),
            .update(newItem: AccountInfoStorageWrapper(identifier: "row", data: try JSONEncoder().encode(latest)))
        ])
        XCTAssertEqual(fixture.subscriber.events.count, 2)
        XCTAssertEqual(try fixture.subscriber.events.last?.result.get(), latest)
    }

    func testDeletionClearsPreviousBalance() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self)
        try fixture.emit(self, [.insert(newItem: fixture.data(fixture.normal))])
        fixture.emit(self, [.delete(deletedIdentifier: "wallet-local-contract")])
        XCTAssertEqual(fixture.subscriber.events.count, 3)
        XCTAssertNil(try fixture.subscriber.events.last?.result.get())
    }

    func testEmptyStorageUpdatePublishesAbsentBalance() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self)
        fixture.emit(self, [])
        XCTAssertEqual(fixture.subscriber.events.count, 2)
        XCTAssertNil(try fixture.subscriber.events.last?.result.get())
    }

    func testEthereumNullPayloadPublishesAbsentBalance() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self)
        try fixture.emit(self, [.update(newItem: fixture.data(NSNull()))])
        XCTAssertNil(try fixture.subscriber.events.last?.result.get())
        XCTAssertTrue(fixture.factory.runtimeRequests.isEmpty)
    }

    func testMalformedEthereumPayloadPublishesDecodingFailure() throws {
        let fixture = try WalletLocalSubscriptionFixture(ethereum: true)
        try fixture.subscribe(self)
        fixture.emit(self, [.update(newItem: AccountInfoStorageWrapper(identifier: "row", data: Data([0xFF])))])
        guard case .failure = fixture.subscriber.events.last?.result
        else { return XCTFail("Expected decoding failure") }
        XCTAssertTrue(fixture.factory.runtimeRequests.isEmpty)
    }
}
