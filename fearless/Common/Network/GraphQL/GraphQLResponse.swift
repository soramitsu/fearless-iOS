import Foundation

/// Encodes a value as a GraphQL string literal so that it can be placed into a query string
/// without being able to close the literal or add fields. Cursors come back from the indexer
/// and are sent to it again, so they must be treated as untrusted text.
enum GraphQLQueryLiteral {
    static let maxUtf8Length = 4096

    enum LiteralError: Error { case oversizedValue }

    static func string(_ value: String?) throws -> String {
        guard let value else { return "null" }
        guard value.utf8.count <= maxUtf8Length else { throw LiteralError.oversizedValue }
        return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}

public struct GraphQLError: Decodable, Error {
    public let message: String?
}

public enum GraphQLResponse<T: Decodable>: Decodable {
    case data(T)
    case errors(GraphQLError)

    private struct Raw: Decodable {
        let data: T?
        let errors: [GraphQLError]?
    }

    public init(from decoder: Decoder) throws {
        let raw = try Raw(from: decoder)
        if let errs = raw.errors, let first = errs.first {
            self = .errors(first)
        } else if let d = raw.data {
            self = .data(d)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "GraphQLResponse missing both data and errors")
            )
        }
    }
}
