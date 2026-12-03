import BigInt
import IrohaCrypto
import RobinHood
import RPCTestSupport
import SSFCrypto
import SSFExtrinsicKit
import SSFHelpers
import SSFModels
import SSFRuntimeCodingService
import SSFSigner
import SSFUtils
import XCTest

@testable import SSFTransferService

/// Substrate transfers against a scripted node and the real Polkadot runtime. The wallet signs
/// against the catalog id of the chain; a node that serves another network gets no signature.
final class SubstrateGenesisBindingTests: XCTestCase {
    private let polkadot = Chain.polkadot.genesisHash
    private let kusama = Chain.kusama.genesisHash
    private let eraCheckpoint = String(repeating: "ab", count: 32)

    private var runtimeService: RuntimeProvider?

    override func setUp() async throws {
        try await super.setUp()

        let operationQueue = OperationQueue()
        operationQueue.qualityOfService = .userInitiated
        let chainMetadata = try RuntimeMetadataItem(
            chain: Chain.polkadot.genesisHash,
            version: 1,
            txVersion: 1,
            metadata: loadMetadata()
        )
        let provider = try RuntimeProvider(
            operationQueue: operationQueue,
            usedRuntimePaths: [:],
            chainMetadata: chainMetadata,
            chainTypes: loadResource("types", extension: "json")
        )
        _ = try await provider.readySnapshot()
        runtimeService = provider
    }

    // MARK: - Transfers

    func testTransferIsSignedAgainstTheCatalogGenesisHash() async throws {
        let engine = scriptedNode(genesis: polkadot)
        let signer = try RecordingSigner()
        let service = try makeTransferService(engine: engine, signer: signer, chain: .polkadot)

        let hash = try await service.submit(
            transfer: makeTransfer(chain: .polkadot),
            chainAsset: makeChainAsset(chain: .polkadot)
        )

        XCTAssertEqual(hash, "0x" + String(repeating: "cd", count: 32))
        XCTAssertEqual(engine.requests(for: RPCMethod.submitExtrinsic).count, 1)

        let payloads = signer.payloads
        XCTAssertEqual(payloads.count, 1)
        let payload = try XCTUnwrap(payloads.first)
        XCTAssertLessThan(payload.count, 256, "Longer payloads are hashed before signing")

        // The signed payload ends with spec version, transaction version, genesis hash and the
        // checkpoint block hash of the era.
        let additional = Data(payload.suffix(72))
        XCTAssertEqual(additional.prefix(8), Data([1, 0, 0, 0, 1, 0, 0, 0]))
        XCTAssertEqual(additional.dropFirst(8).prefix(32), try Data(hexStringSSF: polkadot))
        XCTAssertEqual(additional.suffix(32), try Data(hexStringSSF: eraCheckpoint))
    }

    func testTransferIsRefusedWhenTheNodeServesAnotherNetwork() async throws {
        let engine = scriptedNode(genesis: kusama)
        let signer = try RecordingSigner()
        let service = try makeTransferService(engine: engine, signer: signer, chain: .polkadot)

        do {
            _ = try await service.submit(
                transfer: makeTransfer(chain: .polkadot),
                chainAsset: makeChainAsset(chain: .polkadot)
            )
            XCTFail("A node of another network must not receive a signed transfer")
        } catch {
            XCTAssertEqual(
                error as? ExtrinsicGenesisHashError,
                .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
            )
        }

        XCTAssertTrue(signer.payloads.isEmpty, "Nothing may reach the signer")
        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
    }

    func testFeeEstimateIsRefusedWhenTheNodeServesAnotherNetwork() async throws {
        let engine = scriptedNode(genesis: kusama)
        let service = try makeTransferService(
            engine: engine,
            signer: RecordingSigner(),
            chain: .polkadot
        )

        let transfer = try makeTransfer(chain: .polkadot)
        let fees = service.estimateFee(for: transfer, chainAsset: makeChainAsset(chain: .polkadot))

        do {
            for try await fee in fees {
                XCTFail("Unexpected fee \(fee)")
            }
            XCTFail("The estimate must fail")
        } catch {
            XCTAssertEqual(
                error as? ExtrinsicGenesisHashError,
                .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
            )
        }

        XCTAssertTrue(engine.requests(for: RPCMethod.paymentInfo).isEmpty)
    }

    func testFeeEstimateWorksWithTheNodeOfTheChain() async throws {
        let engine = scriptedNode(genesis: polkadot)
        let service = try makeTransferService(
            engine: engine,
            signer: RecordingSigner(),
            chain: .polkadot
        )

        let transfer = try makeTransfer(chain: .polkadot)
        var fees: [BigUInt] = []
        for try await fee in service.estimateFee(
            for: transfer,
            chainAsset: makeChainAsset(chain: .polkadot)
        ) {
            fees.append(fee)
        }

        XCTAssertEqual(fees, [6])
        XCTAssertEqual(engine.requests(for: RPCMethod.paymentInfo).count, 1)
    }

    func testUnrelatedChainIdIsNotAcceptedAsExpectation() async throws {
        // A catalog entry whose id is not a genesis hash can never be signed for.
        let engine = scriptedNode(genesis: polkadot)
        let chain = ChainModelGenerator.generate(name: "bogus", chainId: "polkadot", count: 1)[0]
        let service = try makeTransferService(engine: engine, signer: RecordingSigner(), chain: chain)

        do {
            _ = try await service.submit(
                transfer: makeTransfer(chain: chain),
                chainAsset: makeChainAsset(chain: chain)
            )
            XCTFail("A malformed expectation must fail closed")
        } catch {
            XCTAssertEqual(error as? ExtrinsicGenesisHashError, .malformedExpectedHash("polkadot"))
        }

        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
    }

    // MARK: - Assembly

    func testAssemblyBindsTheExtrinsicServiceToTheChainId() throws {
        let runtimeService = try XCTUnwrap(runtimeService)
        let chain = makeChain(.polkadot)
        let engine = scriptedNode(genesis: kusama)
        let signer = try RecordingSigner()

        let extrinsicService = SubstrateTransferAssembly().makeExtrinsicService(
            accountId: Data(repeating: 2, count: 32),
            cryptoType: .ed25519,
            chain: chain,
            runtimeService: runtimeService,
            connection: engine,
            operationManager: OperationManager()
        )

        let finished = expectation(description: "submit finished")
        var outcome: SubmitExtrinsicResult?
        extrinsicService.submit({ $0 }, signer: signer, runningIn: .global()) { result in
            outcome = result
            finished.fulfill()
        }

        wait(for: [finished], timeout: 60)
        guard case let .failure(error)? = outcome else {
            return XCTFail("The assembled service must refuse a node of another network")
        }
        XCTAssertEqual(
            error as? ExtrinsicGenesisHashError,
            .mismatch(expected: "0x" + polkadot, reported: "0x" + kusama)
        )
        XCTAssertTrue(signer.payloads.isEmpty)
        XCTAssertTrue(engine.requests(for: RPCMethod.submitExtrinsic).isEmpty)
    }

    // MARK: - Fixtures

    private func makeTransferService(
        engine: ScriptedJSONRPCEngine,
        signer: RecordingSigner,
        chain: Chain
    ) throws -> SubstrateTransferService {
        try makeTransferService(engine: engine, signer: signer, chain: makeChain(chain))
    }

    private func makeTransferService(
        engine: ScriptedJSONRPCEngine,
        signer: RecordingSigner,
        chain: ChainModel
    ) throws -> SubstrateTransferService {
        let runtimeService = try XCTUnwrap(runtimeService)
        let extrinsicService = SubstrateTransferAssembly().makeExtrinsicService(
            accountId: Data(repeating: 2, count: 32),
            cryptoType: .ed25519,
            chain: chain,
            runtimeService: runtimeService,
            connection: engine,
            operationManager: OperationManager()
        )

        return SubstrateTransferServiceDefault(
            extrinsicService: extrinsicService,
            callFactory: SubstrateTransferCallFactoryDefault(runtimeService: runtimeService),
            signer: signer
        )
    }

    private func makeChain(_ chain: Chain) -> ChainModel {
        ChainModelGenerator.generate(name: chain.rawValue, chainId: chain.genesisHash, count: 1)[0]
    }

    private func makeChainAsset(chain: Chain) -> ChainAsset {
        makeChainAsset(chain: makeChain(chain))
    }

    private func makeChainAsset(chain: ChainModel) -> ChainAsset {
        let asset = ChainModelGenerator.generateAssetWithId(
            "1",
            symbol: "dot",
            substrateAssetType: .normal,
            currencyId: nil
        )
        return ChainAsset(chain: chain, asset: asset)
    }

    private func makeTransfer(chain: Chain) throws -> SubstrateTransfer {
        try makeTransfer(chain: makeChain(chain))
    }

    private func makeTransfer(chain: ChainModel) throws -> SubstrateTransfer {
        let receiver = try Data(repeating: 3, count: 32).toAddress(using: .sfSubstrate(0))
        return SubstrateTransfer(amount: 10_000_000_000, receiver: receiver, tip: 0)
    }

    /// The node of a chain: it reports the genesis hash it is given, a finalized block 100 for the
    /// era, a fee quote and a transaction hash.
    private func scriptedNode(genesis: String) -> ScriptedJSONRPCEngine {
        let checkpoint = eraCheckpoint

        return ScriptedJSONRPCEngine { request in
            switch request.method {
            case RPCMethod.getBlockHash:
                return .json("\"0x" + (request.params == "[\"0x00000000\"]" ? genesis : checkpoint) + "\"")
            case RPCMethod.getExtrinsicNonce:
                return .json("7")
            case RPCMethod.getFinalizedBlockHash:
                return .json("\"0x" + String(repeating: "ee", count: 32) + "\"")
            case RPCMethod.getBlockHeader:
                return .json(
                    """
                    {"digest":{"logs":[]},"extrinsicsRoot":"0x00","number":"0x64","stateRoot":"0x00",
                    "parentHash":"0x\(String(repeating: "ff", count: 32))"}
                    """
                )
            case RPCMethod.paymentInfo:
                return .json(
                    "{\"inclusionFee\":{\"baseFee\":\"0x1\",\"lenFee\":\"0x2\",\"adjustedWeightFee\":\"0x3\"}}"
                )
            case RPCMethod.submitExtrinsic:
                return .json("\"0x" + String(repeating: "cd", count: 32) + "\"")
            default:
                return nil
            }
        }
    }

    private func loadMetadata() throws -> Data {
        let hex = try String(contentsOf: resourceURL("polkadot-v14-metadata", extension: ""))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        return try Data(hexStringSSF: hex)
    }

    private func loadResource(_ name: String, extension fileExtension: String) throws -> Data {
        try Data(contentsOf: resourceURL(name, extension: fileExtension))
    }

    private func resourceURL(_ name: String, extension fileExtension: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension) else {
            throw FixtureError.missingResource(name)
        }
        return url
    }

    private enum FixtureError: Error {
        case missingResource(String)
    }
}

/// Signs with a throw-away key and remembers every payload it was asked to sign.
private final class RecordingSigner: TransactionSignerProtocol {
    private let signer: DummySigner
    private let lock = NSLock()
    private var recorded: [Data] = []

    init() throws {
        signer = try DummySigner(cryptoType: .ed25519)
    }

    var payloads: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func sign(_ originalData: Data) throws -> IRSignatureProtocol {
        lock.lock()
        recorded.append(originalData)
        lock.unlock()

        return try signer.sign(originalData)
    }
}
