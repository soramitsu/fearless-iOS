@testable import fearless
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils

final class ParachainOperationRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    var hasConnection = true
    var hasRuntime = true
    var runtimeOverride: RuntimeProviderProtocol?
    let runtime: RelayValidatorRuntimeProvider
    init(failingRuntime: Bool = false) throws {
        runtime = try RelayValidatorRuntimeProvider(failing: failingRuntime)
    }

    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? MockConnection() :
        nil
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ?
        (runtimeOverride ?? runtime) : nil
    }
}
