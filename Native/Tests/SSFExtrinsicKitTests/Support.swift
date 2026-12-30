import IrohaCrypto
import RobinHood
import RPCTestSupport
import SSFCrypto
import SSFEraKit
import SSFModels
import SSFRuntimeCodingService
import SSFSigner
import SSFUtils

@testable import SSFExtrinsicKit

/// A runtime that cannot be loaded. A node of another network must be refused without it.
final class UnavailableRuntimeRegistry: RuntimeCodingServiceProtocol {
    struct Unavailable: Error {}

    var snapshot: RuntimeSnapshot? { nil }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        BaseOperation.createWithError(Unavailable())
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        throw Unavailable()
    }
}

/// Remembers every payload it is asked to sign and refuses to sign it.
final class RefusingSigner: TransactionSignerProtocol {
    struct Refused: Error {}

    private let lock = NSLock()
    private var recorded: [Data] = []

    var payloads: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        lock.lock()
        recorded.append(originalData)
        lock.unlock()

        throw Refused()
    }
}

/// A node that serves the chain with the given genesis hash (hex without prefix).
func scriptedNode(genesis: String, nonce: Int = 3) -> ScriptedJSONRPCEngine {
    ScriptedJSONRPCEngine { request in
        switch request.method {
        case "chain_getBlockHash":
            return .json("\"0x\(genesis)\"")
        case "system_accountNextIndex":
            return .json("\(nonce)")
        default:
            return nil
        }
    }
}

func makeFactory(
    engine: JSONRPCEngine,
    expectedGenesisHash: String,
    runtimeRegistry: RuntimeCodingServiceProtocol = UnavailableRuntimeRegistry(),
    eraOperationFactory: ExtrinsicEraOperationFactoryProtocol = ImmortalEraOperationFactory()
) -> ExtrinsicOperationFactory {
    ExtrinsicOperationFactory(
        accountId: Data(repeating: 1, count: 32),
        chainFormat: .sfSubstrate(0),
        cryptoType: .sr25519,
        runtimeRegistry: runtimeRegistry,
        engine: engine,
        expectedGenesisHash: expectedGenesisHash,
        eraOperationFactory: eraOperationFactory
    )
}
