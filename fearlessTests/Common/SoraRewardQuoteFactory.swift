import Foundation
import RobinHood
import SSFUtils
@testable import fearless

final class SoraRewardQuoteFactory: PolkaswapOperationFactoryProtocol {
    func fetchQuote(dexId: UInt32, params: PolkaswapQuoteParams, timeout _: TimeInterval, completion: @escaping (Result<SwapValues, Error>) -> Void) {
        let operation = createPolkaswapQuoteOperation(dexId: dexId, params: params)
        completion(operation.result ?? .failure(NSError(domain: "missing fixture quote", code: 1)))
    }

    struct Request { let dexId: UInt32; let params: PolkaswapQuoteParams }
    private let lock = NSLock()
    private var requests: [Request] = []
    var responses: [UInt32: Result<SwapValues, Error>] = [:]
    var received: [Request] { lock.lock(); defer { lock.unlock() }; return requests }
    func createPolkaswapQuoteOperation(
        dexId: UInt32,
        params: PolkaswapQuoteParams
    ) -> JSONRPCOperation<[PolkaswapJSON], SwapValues> {
        lock.lock(); requests
            .append(Request(dexId: dexId, params: params)); let result = responses[dexId]; lock.unlock()
        let operation = JSONRPCOperation<[PolkaswapJSON], SwapValues>(
            engine: MockConnection(),
            method: "fixture-no-network"
        )
        operation.result = result ?? .failure(NSError(domain: "missing fixture quote", code: 1))
        return operation
    }

    func createIsPathAvailableOperation(
        dexId _: UInt32,
        from _: String,
        to _: String
    ) -> JSONRPCOperation<[PolkaswapJSON], Bool> {
        let operation = JSONRPCOperation<[PolkaswapJSON], Bool>(engine: MockConnection(), method: "unexpected-path")
        operation.result = .failure(NSError(domain: "unexpected path lookup", code: 1))
        return operation
    }

    func createGetAvailableMarketAlgorithmsOperation(
        dexId _: UInt32,
        from _: String,
        to _: String
    ) -> JSONRPCOperation<[PolkaswapJSON], [String]> {
        let operation = JSONRPCOperation<[PolkaswapJSON], [String]>(
            engine: MockConnection(), method: "unexpected-market"
        )
        operation.result = .failure(NSError(domain: "unexpected market lookup", code: 1))
        return operation
    }

    func createIsPathAvalableAndMarketCompoundOperation(
        dexId _: UInt32,
        from _: String,
        to _: String
    ) -> CompoundOperationWrapper<(isAvailable: Bool, markets: [String])> {
        .createWithError(NSError(domain: "unexpected path wrapper", code: 1))
    }

    func createDexInfosOperation() -> CompoundOperationWrapper<[UInt32]> {
        .createWithError(NSError(domain: "unexpected dex lookup", code: 1))
    }
}
