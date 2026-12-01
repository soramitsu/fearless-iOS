import BigInt
import Foundation
import SSFModels

public struct TypedMessageDomain: Codable {
    public let name: String?
    public let version: String?
    public let chainId: Int?
    public let verifyingContract: String?
    public let salt: String?
    private let chainIdValue: String?

    private enum CodingKeys: String, CodingKey {
        case name
        case version
        case chainId
        case verifyingContract
        case salt
    }

    public init(
        name: String?,
        version: String?,
        chainId: Int?,
        verifyingContract: String?,
        salt: String? = nil
    ) {
        self.name = name
        self.version = version
        self.chainId = chainId
        self.verifyingContract = verifyingContract
        self.salt = salt
        chainIdValue = chainId.map { String($0) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        name = try container.decodeIfPresent(String.self, forKey: .name)
        version = try container.decodeIfPresent(String.self, forKey: .version)
        chainIdValue = try Self.decodeChainId(container)
        chainId = chainIdValue.flatMap { Int($0) }
        verifyingContract = try container.decodeIfPresent(String.self, forKey: .verifyingContract)
        salt = try container.decodeIfPresent(String.self, forKey: .salt)
    }

    private static func decodeChainId(_ container: KeyedDecodingContainer<CodingKeys>) throws -> String? {
        guard container.contains(.chainId), try !container.decodeNil(forKey: .chainId) else { return nil }
        let text: String
        if let string = try? container.decode(String.self, forKey: .chainId) {
            text = string
        } else {
            text = try String(container.decode(UInt64.self, forKey: .chainId))
        }
        guard let number = ABIEncoder.convertToBigUInt(text as AnyObject), number.bitWidth <= 256 else {
            throw TypedMessageSignError.invalidData
        }
        return String(number, radix: 10)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(version, forKey: .version)
        if let chainId {
            try container.encode(chainId, forKey: .chainId)
        } else {
            try container.encodeIfPresent(chainIdValue, forKey: .chainId)
        }
        try container.encodeIfPresent(verifyingContract, forKey: .verifyingContract)
        try container.encodeIfPresent(salt, forKey: .salt)
    }

    func encoded() -> [String: AnyObject] {
        guard let data = try? JSONEncoder().encode(self) else {
            return [:]
        }

        let json = try? JSONSerialization.jsonObject(with: data, options: [])
        return (json as? [String: AnyObject]) ?? [:]
    }
}
