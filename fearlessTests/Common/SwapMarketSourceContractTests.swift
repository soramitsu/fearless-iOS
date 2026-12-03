import XCTest
@testable import fearless

final class SwapMarketSourceContractTests: XCTestCase {
    func testMissingEitherAssetCannotCreateMarketSource() {
        let settings = PolkaswapContractFixture().settings
        XCTAssertNil(SwapMarketSource(fromAssetId: nil, toAssetId: "bbb", remoteSettings: settings))
        XCTAssertNil(SwapMarketSource(fromAssetId: "aaa", toAssetId: nil, remoteSettings: settings))
    }

    func testUnloadedStateOffersSmartWithoutInventingRemoteSources() throws {
        let source = try makeSource()
        XCTAssertFalse(source.isLoaded())
        XCTAssertTrue(source.isEmpty())
        XCTAssertEqual(source.getMarketSources(), [.smart])
        XCTAssertTrue(source.getRemoteMarketSources().isEmpty)
        XCTAssertNil(source.getMarketSource(at: 0))
    }

    func testEmptyServerMarketsStillOfferSmartRouting() throws {
        let source = try makeSource()
        source.didLoad([])
        XCTAssertTrue(source.isLoaded())
        XCTAssertFalse(source.isEmpty())
        XCTAssertEqual(source.getMarketSources(), [.smart])
        XCTAssertTrue(source.getRemoteMarketSources().isEmpty)
    }

    func testExplicitMarketsAddSmartOnlyAsLocalChoice() throws {
        let source = try makeSource()
        source.didLoad([.xyk, .tbc])
        XCTAssertEqual(source.getMarketSources(), [.xyk, .tbc, .smart])
        XCTAssertEqual(source.getRemoteMarketSources(), ["XYKPool", "MulticollateralBondingCurvePool"])
    }

    func testExistingSmartChoiceIsNotRepeated() throws {
        let source = try makeSource()
        source.didLoad([.smart, .xyk])
        XCTAssertEqual(source.getMarketSources(), [.smart, .xyk])
    }

    func testForcedSmartPairDoesNotDuplicateExistingSmart() throws {
        for reverse in [false, true] {
            let source = try makeSource(from: reverse ? "force" : "xstusd", destination: reverse ? "xstusd" : "force")
            source.didLoad([.smart, .xyk])
            XCTAssertEqual(source.getMarketSources(), [.smart, .xyk])
        }
    }

    func testRepeatedServerMarketDoesNotCreateDuplicateChoicesOrRequests() throws {
        let source = try makeSource()
        source.didLoad([.xyk, .xyk, .smart, .smart])
        XCTAssertEqual(source.getMarketSources(), [.xyk, .smart])
        XCTAssertEqual(source.getRemoteMarketSources(), ["XYKPool"])
    }

    func testReloadReplacesEarlierMarketAvailability() throws {
        let source = try makeSource()
        source.didLoad([.xyk])
        source.didLoad([.tbc])
        XCTAssertEqual(source.getMarketSources(), [.tbc, .smart])
        XCTAssertFalse(source.contains(.xyk))
        XCTAssertTrue(source.contains(.tbc))
    }

    func testMarketIndexAndLookupRespectBounds() throws {
        let source = try makeSource()
        source.didLoad([.xyk])
        XCTAssertEqual(source.index(of: .xyk), 0)
        XCTAssertEqual(source.index(of: .smart), 1)
        XCTAssertNil(source.index(of: .tbc))
        XCTAssertEqual(source.getMarketSource(at: 0), .xyk)
        XCTAssertNil(source.getMarketSource(at: -1))
        XCTAssertNil(source.getMarketSource(at: 2))
    }

    private func makeSource(from: String = "aaa", destination: String = "bbb") throws -> SwapMarketSource {
        try XCTUnwrap(SwapMarketSource(
            fromAssetId: from, toAssetId: destination,
            remoteSettings: PolkaswapRemoteSettings(
                version: "test", availableDexIds: [], availableSources: [.smart, .xyk, .tbc],
                forceSmartIds: ["force"], xstusdId: "xstusd"
            )
        ))
    }
}
