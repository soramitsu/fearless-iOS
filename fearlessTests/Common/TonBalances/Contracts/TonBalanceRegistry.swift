import Foundation
@testable import fearless

final class TonBalanceRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    var factory: TonAPIClientFactory?
    override func getTonApiClientFactory() throws -> TonAPIClientFactory {
        guard let factory = factory else { throw ChainRegistryError.connectionUnavailable }
        return factory
    }
}
