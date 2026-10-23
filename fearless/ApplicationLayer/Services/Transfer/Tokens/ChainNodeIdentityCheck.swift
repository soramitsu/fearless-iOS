import Foundation
import SSFUtils

/// What a node says about the chain it serves.
struct ChainNodeIdentity: Equatable {
    let genesisHash: String
    let addressPrefix: UInt16?
    let tokenDecimals: UInt32?
}

enum ChainNodeIdentityError: Error, Equatable {
    case genesisMismatch
    case addressPrefixMismatch
    case decimalsMismatch
}

extension ChainNodeIdentityError: ErrorContentConvertible {
    func toErrorContent(for locale: Locale?) -> ErrorContent {
        ErrorContent(
            title: R.string.localizable.commonErrorGeneralTitle(preferredLanguages: locale?.rLanguages),
            message: R.string.localizable.chainUnsupportedText(preferredLanguages: locale?.rLanguages)
        )
    }
}

/// Compares a node's answers with the chain the wallet believes it is talking to. Amounts are
/// scaled by the catalog's decimals and extrinsics are signed against the genesis hash the node
/// reports, so a node that serves a different network (or the same network after its parameters
/// changed) must stop a send instead of moving funds with the wrong scale.
enum ChainNodeIdentityCheck {
    static func normalizedHash(_ value: String) -> String {
        let lowercased = value.lowercased()
        return lowercased.hasPrefix("0x") ? String(lowercased.dropFirst(2)) : lowercased
    }

    /// The genesis hash is mandatory. The address prefix and decimals are compared only when the
    /// node reports them, because some nodes omit `system_properties` fields.
    static func verify(
        _ identity: ChainNodeIdentity,
        expectedGenesisHash: String,
        expectedAddressPrefix: UInt16,
        expectedDecimals: UInt32
    ) throws {
        guard normalizedHash(identity.genesisHash) == normalizedHash(expectedGenesisHash) else {
            throw ChainNodeIdentityError.genesisMismatch
        }

        if let reportedPrefix = identity.addressPrefix, reportedPrefix != expectedAddressPrefix {
            throw ChainNodeIdentityError.addressPrefixMismatch
        }

        if let reportedDecimals = identity.tokenDecimals, reportedDecimals != expectedDecimals {
            throw ChainNodeIdentityError.decimalsMismatch
        }
    }
}

/// Reads `chain_getBlockHash(0)` and `system_properties` from the chain's own connection.
final class ChainNodeIdentityFetcher {
    private let engine: JSONRPCEngine

    init(engine: JSONRPCEngine) {
        self.engine = engine
    }

    func fetchIdentity() async throws -> ChainNodeIdentity {
        async let genesis: String = call("chain_getBlockHash", params: [0])
        async let properties: SystemProperties? = try? await call("system_properties", params: [String]?.none)

        let genesisHash = try await genesis
        let reported = await properties

        return ChainNodeIdentity(
            genesisHash: genesisHash,
            addressPrefix: reported?.addressPrefix,
            tokenDecimals: reported?.tokenDecimals
        )
    }

    private func call<P: Codable, T: Decodable>(_ method: String, params: P?) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            // A connection that is reset can report the same request more than once.
            let resumeOnce = ResumeOnce()
            do {
                _ = try engine.callMethod(method, params: params) { (result: Result<T, Error>) in
                    guard resumeOnce.claim() else { return }
                    continuation.resume(with: result)
                }
            } catch {
                if resumeOnce.claim() {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

private final class ResumeOnce {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}

struct SystemProperties: Decodable, Equatable {
    let addressPrefix: UInt16?
    let tokenDecimals: UInt32?

    private enum CodingKeys: String, CodingKey {
        case ss58Format
        /// Reef's chain spec spells the key without a capital F.
        case ss58format
        case tokenDecimals
    }

    init(addressPrefix: UInt16?, tokenDecimals: UInt32?) {
        self.addressPrefix = addressPrefix
        self.tokenDecimals = tokenDecimals
    }

    /// `tokenDecimals` is a number on single-token chains and a list on multi-token chains; the
    /// first entry is the native token either way.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        addressPrefix = (try? container.decode(UInt16.self, forKey: .ss58Format))
            ?? (try? container.decode(UInt16.self, forKey: .ss58format))

        if let single = try? container.decode(UInt32.self, forKey: .tokenDecimals) {
            tokenDecimals = single
        } else if let list = try? container.decode([UInt32].self, forKey: .tokenDecimals) {
            tokenDecimals = list.first
        } else {
            tokenDecimals = nil
        }
    }
}
