import Foundation
import RobinHood
import SSFModels
import SSFUtils

/// Why a node was refused as the signing context of an extrinsic.
///
/// A signed extrinsic commits to the genesis hash of the chain it is meant for. The wallet
/// scales amounts with the decimals of the catalog entry it believes it is talking to, so the
/// hash it signs against has to come from that same catalog entry. A node that serves another
/// network (or the same network after a re-genesis) must not be able to choose it.
public enum ExtrinsicGenesisHashError: Error, Equatable {
    /// The expected hash (the catalog chain id) is not a 32-byte hex string.
    case malformedExpectedHash(String)
    /// The node answered `chain_getBlockHash(0)` with something that is not a 32-byte hex string.
    case malformedReportedHash(String)
    /// The node's genesis hash is not the expected one. Both values are canonical (`0x`,
    /// lowercase).
    case mismatch(expected: String, reported: String)
}

public enum ExtrinsicGenesisHash {
    private static let hashLength = 32

    /// The canonical spelling of a 32-byte hash: `0x` followed by 64 lowercase hex digits. The
    /// prefix and the case are optional in the input, nothing else is accepted.
    public static func canonical(_ value: String) -> String? {
        let lowercased = value.lowercased()
        let digits = lowercased.hasPrefix("0x") ? lowercased.dropFirst(2) : lowercased[...]

        let bytes = digits.utf8

        guard bytes.count == hashLength * 2, bytes.allSatisfy(isLowercaseHexDigit) else {
            return nil
        }

        return "0x" + digits
    }

    private static func isLowercaseHexDigit(_ byte: UInt8) -> Bool {
        (0x30 ... 0x39).contains(byte) || (0x61 ... 0x66).contains(byte)
    }

    /// Returns the canonical expected hash when `reported` is the same hash and throws otherwise.
    public static func verify(reported: String, expected: String) throws -> String {
        guard let expectedHash = canonical(expected) else {
            throw ExtrinsicGenesisHashError.malformedExpectedHash(expected)
        }

        guard let reportedHash = canonical(reported) else {
            throw ExtrinsicGenesisHashError.malformedReportedHash(reported)
        }

        guard reportedHash == expectedHash else {
            throw ExtrinsicGenesisHashError.mismatch(expected: expectedHash, reported: reportedHash)
        }

        return expectedHash
    }
}

/// Reads `chain_getBlockHash(0)` from the connection and succeeds only when the node serves the
/// chain whose genesis hash is `expectedGenesisHash`. The result is the canonical expected hash,
/// which is what the extrinsic builder signs against.
///
/// The request is the operation's own, so a dependent operation (or a caller that enqueues only
/// this operation) can never observe an unchecked answer.
public final class VerifiedGenesisHashOperation: BaseOperation<String> {
    private let request: JSONRPCListOperation<String>
    private let expectedGenesisHash: String

    public init(engine: JSONRPCEngine, expectedGenesisHash: String) {
        self.expectedGenesisHash = expectedGenesisHash
        request = JSONRPCListOperation<String>(
            engine: engine,
            method: RPCMethod.getBlockHash,
            parameters: [BlockNumber(0).toHex()]
        )

        super.init()
    }

    override public func main() {
        super.main()

        if isCancelled {
            return
        }

        if result != nil {
            return
        }

        // A malformed expectation is a programming or catalog error; do not even ask the node.
        guard ExtrinsicGenesisHash.canonical(expectedGenesisHash) != nil else {
            result = .failure(ExtrinsicGenesisHashError.malformedExpectedHash(expectedGenesisHash))
            return
        }

        request.main()

        switch request.result {
        case let .success(reported):
            do {
                result = try .success(
                    ExtrinsicGenesisHash.verify(reported: reported, expected: expectedGenesisHash)
                )
            } catch {
                result = .failure(error)
            }
        case let .failure(error):
            result = .failure(error)
        case .none:
            if !isCancelled {
                result = .failure(BaseOperationError.unexpectedDependentResult)
            }
        }
    }

    override public func cancel() {
        super.cancel()
        request.cancel()
    }
}
