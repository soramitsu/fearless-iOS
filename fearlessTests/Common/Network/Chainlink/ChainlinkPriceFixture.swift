import Foundation
import RobinHood
import SSFModels
import Web3
import XCTest
@testable import fearless

enum ChainlinkPriceFixture {
    static let contract = "0x" + String(repeating: "33", count: 20)

    static func asset(
        contract: String? = contract,
        precision: Int16? = 8,
        coingeckoId: String? = "synthetic-price"
    ) -> ChainAsset {
        let asset = AssetModel(
            id: "synthetic", name: "Synthetic price asset", symbol: "SYN", precision: 18,
            isUtility: false, isNative: false,
            priceProvider: contract.map { PriceProvider(type: .chainlink, id: $0, precision: precision) },
            coingeckoPriceId: coingeckoId
        )
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: "1", paraId: nil, name: "Synthetic price network",
            assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            options: [.ethereum], iosMinAppVersion: nil, identityChain: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    /// Literal ABI words: round 42, answer 12345 by default, timestamps 100 and 101,
    /// answered-in-round 42. No production ABI encoder participates in this oracle.
    static func response(answer: String = "3039") -> String {
        "0x" + ["2a", answer, "64", "65", "2a"].map {
            String(repeating: "0", count: 64 - $0.count) + $0
        }.joined()
    }

    static func operation(
        provider: EthereumBalanceProvider,
        asset: ChainAsset = asset()
    ) throws -> BaseOperation<PriceData> {
        try XCTUnwrap(ChainlinkOperationFactoryImpl().priceCall(for: asset, connection: Web3(provider: provider).eth))
    }

    static func price(_ operation: BaseOperation<PriceData>) throws -> PriceData {
        operation.start()
        XCTAssertTrue(operation.isFinished)
        return try XCTUnwrap(operation.result).get()
    }

    static func expectFailure(
        _ operation: BaseOperation<PriceData>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        operation.start()
        XCTAssertTrue(operation.isFinished, file: file, line: line)
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get(), file: file, line: line)
    }
}
