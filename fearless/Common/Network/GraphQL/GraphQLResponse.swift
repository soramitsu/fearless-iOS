import Foundation

enum GraphQLQueryLiteral {
    enum EncodingError: Error { case oversizedCursor }

    static func string(_ value: String?) throws -> String {
        guard let value else { return "null" }
        guard value.utf8.count <= 4096 else { throw EncodingError.oversizedCursor }
        return try String(decoding: JSONEncoder().encode(value), as: UTF8.self)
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
        } else if let responseData = raw.data {
            self = .data(responseData)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "GraphQLResponse missing both data and errors")
            )
        }
    }
}
