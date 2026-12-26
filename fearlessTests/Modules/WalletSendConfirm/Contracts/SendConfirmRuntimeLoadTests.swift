import BigInt
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class SendConfirmRuntimeLoadTests: XCTestCase {
    func testSetupSubscribesSelectedUtilityAssetAndPreparesItsConstantsAndFee() async throws {
        let f = SendConfirmRuntimeFixture()
        f.interactor.setup()
        await f.wait { f.service.listeners.count == 1 && f.deposit.assets.count == 1 }
        XCTAssertEqual(f.adapter.subscriptions.map { $0.map(\.identifier) }, [[f.asset.identifier]])
        XCTAssertEqual(f.provider.requested.map(\.identifier), [f.asset.identifier, f.asset.identifier])
        XCTAssertTrue(f.remote.assets.isEmpty)
        let transfer = try XCTUnwrap(f.service.estimates.first)
        XCTAssertEqual(transfer.amount, 125); XCTAssertEqual(transfer.receiver, "recipient")
        XCTAssertEqual(transfer.tip, 9); XCTAssertEqual(transfer.appId, 4)
    }

    func testTokenSetupSubscribesBothTokenAndNativeFeeBalance() async {
        let f = SendConfirmRuntimeFixture(asset: SendConfirmationFixture.mixedAsset())
        f.interactor.setup()
        await f.wait { f.service.listeners.count == 1 }
        XCTAssertEqual(f.adapter.subscriptions.first?.map(\.asset.id), ["1", "0"])
    }

    func testTokenWithoutUtilityAssetDoesNotSubscribeSameBalanceTwice() async {
        let f = SendConfirmRuntimeFixture(asset: SendPresenterFixture.chainAsset(chainId: "custom", symbol: "CUSTOM", precision: 3, utility: false))
        f.interactor.setup()
        await f.wait { f.service.listeners.count == 1 }
        XCTAssertEqual(f.adapter.subscriptions.first?.map(\.identifier), [f.asset.identifier])
    }

    func testBitcoinSetupFetchesRemoteBalanceAndPublishesZeroDeposit() async throws {
        let chain = UniversalWalletRegistry.bitcoinMainnetChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let f = SendConfirmRuntimeFixture(asset: ChainAsset(chain: chain, asset: asset))
        f.interactor.setup()
        await f.wait { f.output.balances.count == 1 && f.service.listeners.count == 1 }
        XCTAssertTrue(f.adapter.subscriptions.isEmpty); XCTAssertTrue(f.deposit.assets.isEmpty)
        XCTAssertEqual(f.remote.assets.map(\.identifier), [f.asset.identifier])
        XCTAssertEqual(f.remote.wallets, [f.wallet.metaId])
        XCTAssertEqual(try f.output.minimums.first?.get(), 0)
        XCTAssertEqual(try f.output.balances.first?.0.get()?.data.free, 87)
        XCTAssertTrue(f.output.deliveryThreads.allSatisfy { $0 })
    }

    func testBitcoinRemoteFailureReachesPresenterOnMain() async throws {
        let chain = UniversalWalletRegistry.bitcoinMainnetChainModel
        let f = try SendConfirmRuntimeFixture(asset: ChainAsset(chain: chain, asset: XCTUnwrap(chain.assets.first)))
        let error = NSError(domain: "remote-balance", code: 71)
        f.remote.result = .failure(error); f.interactor.setup()
        await f.wait { f.output.balances.count == 1 }
        XCTAssertThrowsError(try f.output.balances[0].0.get()) { XCTAssertEqual($0 as NSError, error) }
        XCTAssertTrue(f.output.deliveryThreads.allSatisfy { $0 })
    }

    func testDepositResultPreservesLargeAmountAndSelectedAsset() async throws {
        let f = SendConfirmRuntimeFixture(); f.interactor.provideConstants()
        await f.wait { f.deposit.completions.count == 1 }
        let amount = BigUInt(1) << 180
        f.deposit.completions[0](.success(amount)); await f.settle()
        XCTAssertEqual(f.deposit.assets.map(\.identifier), [f.asset.identifier])
        XCTAssertEqual(try f.output.minimums.last?.get(), amount)
    }

    func testDepositServiceFailureIsNotConvertedToZero() async throws {
        let f = SendConfirmRuntimeFixture(); f.interactor.provideConstants()
        await f.wait { f.deposit.completions.count == 1 }
        let error = NSError(domain: "deposit", code: 72)
        f.deposit.completions[0](.failure(error)); await f.settle()
        XCTAssertThrowsError(try XCTUnwrap(f.output.minimums.last).get()) { XCTAssertEqual($0 as NSError, error) }
    }

    func testDependencyFailureDuringConstantsIsDeliveredInsteadOfSilentlyDiscarded() async throws {
        let f = SendConfirmRuntimeFixture(); let error = NSError(domain: "constant-dependencies", code: 73)
        f.provider.error = error; f.interactor.provideConstants()
        await f.wait { !f.output.minimums.isEmpty }
        XCTAssertThrowsError(try XCTUnwrap(f.output.minimums.last).get()) { XCTAssertEqual($0 as NSError, error) }
        XCTAssertTrue(f.deposit.assets.isEmpty)
    }

    func testDepositCallbackFromBackgroundQueueIsDeliveredOnMain() async throws {
        let f = SendConfirmRuntimeFixture(); f.interactor.provideConstants()
        await f.wait { f.deposit.completions.count == 1 }
        let completion = try XCTUnwrap(f.deposit.completions.first)
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { completion(.success(12)); continuation.resume() }
        }
        await f.settle()
        XCTAssertEqual(try f.output.minimums.last?.get(), 12)
        XCTAssertEqual(f.output.deliveryThreads, [true])
    }

    func testOlderDepositRequestCannotReplaceRefreshedConstants() async throws {
        let f = SendConfirmRuntimeFixture(); f.interactor.provideConstants()
        await f.wait { f.deposit.completions.count == 1 }
        f.interactor.provideConstants(); await f.wait { f.deposit.completions.count == 2 }
        f.deposit.completions[1](.success(20)); f.deposit.completions[0](.success(99)); await f.settle()
        XCTAssertEqual(try f.output.minimums.map { try $0.get() }, [20])
    }

    func testFeeDependencyFailureReachesPresenterOnMain() async throws {
        let f = SendConfirmRuntimeFixture(); let error = NSError(domain: "fee-dependencies", code: 74)
        f.provider.error = error; f.interactor.refreshFee()
        await f.wait { f.output.fees.count == 1 }
        XCTAssertThrowsError(try f.output.fees[0].get()) { XCTAssertEqual($0 as NSError, error) }
        XCTAssertTrue(f.service.listeners.isEmpty); XCTAssertEqual(f.output.deliveryThreads, [true])
    }

    func testXorlessSetupLoadsBalanceAndConstantsWithoutStandardFeeSubscription() async {
        let f = SendConfirmRuntimeFixture(xorless: true); f.interactor.setup()
        await f.wait { f.deposit.completions.count == 1 }
        XCTAssertEqual(f.adapter.subscriptions.count, 1); XCTAssertTrue(f.service.listeners.isEmpty)
        XCTAssertEqual(f.provider.requested.count, 1)
    }

    func testBalanceSubscriptionPreservesAbsentBalanceAndFailure() async throws {
        let f = SendConfirmRuntimeFixture(); f.interactor.setup()
        await f.wait { f.service.listeners.count == 1 }
        let handler = try XCTUnwrap(f.adapter.latestHandler)
        handler.handleAccountInfo(result: .success(nil), accountId: Data([1]), chainAsset: f.asset)
        let error = NSError(domain: "subscribed-balance", code: 75)
        handler.handleAccountInfo(result: .failure(error), accountId: Data([1]), chainAsset: f.asset)
        await f.settle()
        XCTAssertEqual(f.output.balances.count, 2); XCTAssertNil(try f.output.balances[0].0.get())
        XCTAssertThrowsError(try f.output.balances[1].0.get()) { XCTAssertEqual($0 as NSError, error) }
    }
}
