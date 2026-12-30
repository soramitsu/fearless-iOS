import XCTest
import Web3
@testable import fearless

@MainActor
final class EthereumBalanceLifecycleTests: EthereumBalanceTestCase {
    func testHeldNativeReplyCompletesAndCachesOriginalRequest() async throws {
        let context = fixture()
        let held = expectation(description: "native continuation installed")
        context.provider.holdNext("eth_getBalance") { held.fulfill() }
        let task = Task {
            try await context.service.fetch(
                for: EthereumBalanceFixture.asset(),
                accountId: EthereumBalanceFixture.account
            )
        }
        await fulfillment(of: [held], timeout: 3)
        XCTAssertTrue(context.repository.rows.isEmpty)
        context.provider.releaseHeld(.success("0x54"))
        let result = try await task.value
        XCTAssertEqual(result.1?.data.free, 84)
        await context.operations.drain()
        XCTAssertEqual(try context.decodedRows().first?.1.data.free, 84)
    }

    func testCancelledNativeFetchCannotCacheLateSuccessfulReply() async {
        let context = fixture()
        let held = expectation(description: "native continuation installed")
        context.provider.holdNext("eth_getBalance") { held.fulfill() }
        let task = Task {
            try await context.service.fetch(
                for: EthereumBalanceFixture.asset(),
                accountId: EthereumBalanceFixture.account
            )
        }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        context.provider.releaseHeld(.success("0x54"))
        let result = await task.result
        switch result {
        case .success: XCTFail("Cancelled balance request must not succeed")
        case let .failure(error): XCTAssertTrue(error is CancellationError)
        }
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testCancelledTokenFetchCannotCacheLateAbiReply() async {
        let context = fixture()
        let held = expectation(description: "token continuation installed")
        context.provider.holdNext("eth_call") { held.fulfill() }
        let task = Task {
            try await context.service.fetch(
                for: EthereumBalanceFixture.asset(.erc20), accountId: EthereumBalanceFixture.account
            )
        }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        context.provider.releaseHeld(.success(EthereumBalanceFixture.encodedToken(901)))
        let result = await task.result
        switch result {
        case .success: XCTFail("Cancelled token request must not succeed")
        case let .failure(error): XCTAssertTrue(error is CancellationError)
        }
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testCancelledBatchCannotCacheLateChildReply() async {
        let context = fixture()
        let held = expectation(description: "batch continuation installed")
        context.provider.holdNext("eth_getBalance") { held.fulfill() }
        let task = Task {
            try await context.service.fetch(
                for: [EthereumBalanceFixture.asset()], wallet: EthereumBalanceFixture.wallet()
            )
        }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        context.provider.releaseHeld(.success("0x54"))
        let result = await task.result
        switch result {
        case .success: XCTFail("Cancelled batch must not succeed")
        case let .failure(error): XCTAssertTrue(error is CancellationError)
        }
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testConcurrentAccountsRetainOwnCacheIdentitiesAfterReverseCompletion() async throws {
        let context = fixture()
        let held = expectation(description: "first account continuation installed")
        context.provider.holdNext("eth_getBalance") { held.fulfill() }
        let first = Task {
            try await context.service.fetch(
                for: EthereumBalanceFixture.asset(),
                accountId: EthereumBalanceFixture.account
            )
        }
        await fulfillment(of: [held], timeout: 3)
        let second = try await context.service.fetch(
            for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.replacement
        )
        XCTAssertEqual(second.1?.data.free, 42)
        context.provider.releaseHeld(.success("0x54"))
        let firstResult = try await first.value
        XCTAssertEqual(firstResult.1?.data.free, 84)
        await context.operations.drain()
        let saved = try Dictionary(uniqueKeysWithValues: context.decodedRows().map { ($0.0, $0.1.data.free) })
        XCTAssertEqual(try saved[EthereumBalanceFixture.localKey(
            "native:1:" + String(repeating: "11", count: 20)
        )], 84)
        XCTAssertEqual(try saved[EthereumBalanceFixture.localKey(
            "native:1:" + String(repeating: "22", count: 20)
        )], 42)
    }

    func testCancellationCompletesWithoutWaitingForNativeTransportReply() async {
        let context = fixture()
        let held = expectation(description: "native continuation installed")
        let finished = expectation(description: "cancelled task released")
        context.provider.holdNext("eth_getBalance") { held.fulfill() }
        let task = Task {
            defer { finished.fulfill() }
            return try await context.service.fetch(
                for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
            )
        }
        await fulfillment(of: [held], timeout: 3)
        task.cancel()
        await fulfillment(of: [finished], timeout: 3)
        context.provider.releaseHeld(.success("0x54"))
        if case .success = await task.result {
            XCTFail("Cancellation must reject")
        }
        await context.operations.drain()
        XCTAssertTrue(context.repository.rows.isEmpty)
    }

    func testRepeatedTransportReplyCompletesAndPersistsOnlyOnce() async throws {
        let context = fixture()
        let held = expectation(description: "native continuation installed")
        context.provider.holdNext("eth_getBalance") { held.fulfill() }
        let task = Task {
            try await context.service.fetch(
                for: EthereumBalanceFixture.asset(), accountId: EthereumBalanceFixture.account
            )
        }
        await fulfillment(of: [held], timeout: 3)
        context.provider.releaseHeld(.success("0x54"), repetitions: 2)
        let result = try await task.value
        XCTAssertEqual(result.1?.data.free, 84)
        await context.operations.drain()
        XCTAssertEqual(context.repository.rows.count, 1)
    }
}
