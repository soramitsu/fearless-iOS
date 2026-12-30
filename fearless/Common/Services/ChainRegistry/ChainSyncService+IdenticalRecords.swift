import Foundation

extension ChainSyncService {
    /// Compare complete JSON records before model decoding or compatibility coercion.
    /// Conflicting duplicates, including unknown fields, remain a rejected catalogue.
    static func coalescingIdenticalChainRecords(_ data: Data) throws -> Data {
        guard let records = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return data }
        var seen: [String: Data] = [:]
        var unique: [[String: Any]] = []
        for record in records {
            guard let identifier = record["chainId"] as? String else {
                unique.append(record)
                continue
            }
            let canonical = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            if let previous = seen[identifier] {
                guard previous == canonical else { throw ChainSyncServiceError.duplicateRemoteChainIdentifier(identifier) }
            } else {
                seen[identifier] = canonical
                unique.append(record)
            }
        }
        guard unique.count != records.count else { return data }
        return try JSONSerialization.data(withJSONObject: unique, options: [.sortedKeys])
    }
}
