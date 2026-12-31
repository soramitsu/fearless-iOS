@testable import fearless
import XCTest

@MainActor
final class LiquidityRemoveViewStateTests: XCTestCase {
    func testAssetModelsKeepIndependentSymbols() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        await drain()
        XCTAssertEqual(fixture.view.fromBalances.last??.symbol, "AAA")
        XCTAssertEqual(fixture.view.toBalances.last??.symbol, "BBB")
    }

    func testNetworkFeeUsesNativePrecision() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.didReceiveFee(125)
        await drain()
        XCTAssertEqual(fixture.view.fees.last??.amount, "1.25 XOR")
    }

    func testPercentageUpdatesBothInputModels() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.25)
        await drain()
        XCTAssertEqual(fixture.view.fromInputs.last??.decimalAmount, Decimal(string: "2.5"))
        XCTAssertEqual(fixture.view.toInputs.last??.decimalAmount, 5)
    }

    func testDirectBaseEditingDoesNotReplaceTheSameInputCursorModel() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        await drain()
        let fromCount = fixture.view.fromInputs.count
        let toCount = fixture.view.toInputs.count
        fixture.presenter.updateFromAmount(2)
        await drain()
        XCTAssertEqual(fixture.view.fromInputs.count, fromCount)
        XCTAssertGreaterThan(fixture.view.toInputs.count, toCount)
        XCTAssertEqual(fixture.view.toInputs.last??.decimalAmount, 4)
    }

    func testDirectTargetEditingDoesNotReplaceTheSameInputCursorModel() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        await drain()
        let fromCount = fixture.view.fromInputs.count
        let toCount = fixture.view.toInputs.count
        fixture.presenter.updateToAmount(6)
        await drain()
        XCTAssertGreaterThan(fixture.view.fromInputs.count, fromCount)
        XCTAssertEqual(fixture.view.toInputs.count, toCount)
        XCTAssertEqual(fixture.view.fromInputs.last??.decimalAmount, 3)
    }

    func testAllRequiredInputsEndLoading() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        await drain()
        XCTAssertEqual(fixture.view.loading.last, false)
        XCTAssertEqual(fixture.view.quoteUpdates, 1)
    }

    func testNativeBalanceUsesNativePrecision() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        await drain()
        XCTAssertEqual(fixture.view.xorBalances.last??.amount, "100 XOR")
    }

    func testBaseZeroClearsThePreviouslyCalculatedTargetInput() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateFromAmount(2)
        await drain()
        XCTAssertEqual(fixture.view.toInputs.last??.decimalAmount, 4)
        fixture.presenter.updateFromAmount(0)
        await drain()
        XCTAssertEqual(fixture.view.toInputs.last??.decimalAmount, 0)
    }

    func testTargetZeroClearsThePreviouslyCalculatedBaseInput() async throws {
        let fixture = try LiquidityRemoveFixture()
        fixture.ready()
        fixture.presenter.updateToAmount(6)
        await drain()
        XCTAssertEqual(fixture.view.fromInputs.last??.decimalAmount, 3)
        fixture.presenter.updateToAmount(0)
        await drain()
        XCTAssertEqual(fixture.view.fromInputs.last??.decimalAmount, 0)
    }

    private func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
