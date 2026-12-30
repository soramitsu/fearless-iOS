import SSFModels
import XCTest
@testable import fearless

@MainActor
final class SendConfirmEquilibriumTests: XCTestCase {
    private var asset: ChainAsset {
        SendPresenterFixture.chainAsset(chainId: Chain.equilibrium.genesisHash, symbol: "EQ", precision: 9)
    }

    func testOtherChainsDoNotRequestEquilibriumDependencies() async {
        let f = SendConfirmRuntimeFixture()
        f.interactor.fetchEquilibriumTotalBalance(chainAsset: f.asset, amount: 5)
        await f.settle()
        XCTAssertTrue(f.provider.requested.isEmpty); XCTAssertTrue(f.output.equilibrium.isEmpty)
    }

    func testEquilibriumBalanceUsesRequestedAssetAndUnroundedAmount() async {
        let service = ConfirmEquilibriumService()
        let f = SendConfirmRuntimeFixture(asset: asset, equilibrium: service)
        let amount = Decimal(string: "1.23456789") ?? 0
        f.interactor.fetchEquilibriumTotalBalance(chainAsset: asset, amount: amount)
        await f.wait { f.output.equilibrium.count == 1 }
        XCTAssertEqual(service.requests.first?.0.identifier, asset.identifier)
        XCTAssertEqual(service.requests.first?.1, amount)
        XCTAssertEqual(f.output.equilibrium, [-17]); XCTAssertEqual(f.output.deliveryThreads, [true])
    }

    func testMissingEquilibriumServicePublishesZero() async {
        let f = SendConfirmRuntimeFixture(asset: asset)
        f.interactor.fetchEquilibriumTotalBalance(chainAsset: asset, amount: 2)
        await f.wait { !f.output.equilibrium.isEmpty }
        XCTAssertEqual(f.output.equilibrium, [0])
    }

    func testUnavailableEquilibriumComputationPublishesZero() async {
        let service = ConfirmEquilibriumService(); service.value = nil
        let f = SendConfirmRuntimeFixture(asset: asset, equilibrium: service)
        f.interactor.fetchEquilibriumTotalBalance(chainAsset: asset, amount: 2)
        await f.wait { !f.output.equilibrium.isEmpty }
        XCTAssertEqual(f.output.equilibrium, [0])
    }

    func testOlderEquilibriumRequestCannotReplaceNewAmountComputation() async throws {
        let service = ConfirmEquilibriumService(); service.value = 24
        let f = SendConfirmRuntimeFixture(asset: asset, equilibrium: service)
        f.provider.hold = true
        f.interactor.fetchEquilibriumTotalBalance(chainAsset: asset, amount: 1)
        await f.wait { f.provider.pending.count == 1 }
        f.interactor.fetchEquilibriumTotalBalance(chainAsset: asset, amount: 2)
        await f.wait { f.provider.pending.count == 2 }
        let dependencies = try XCTUnwrap(f.provider.value)
        f.provider.pending[1].resume(returning: dependencies)
        await f.wait { f.output.equilibrium.count == 1 }
        service.value = 98
        f.provider.pending[0].resume(returning: dependencies); f.provider.pending.removeAll()
        await f.settle(); await f.settle()
        XCTAssertEqual(service.requests.map(\.1), [2]); XCTAssertEqual(f.output.equilibrium, [24])
    }
}
