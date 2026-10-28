import Foundation
@testable import fearless

extension SquidHistoryFixture {
    func transfer(
        id: String = "tx", incoming: Bool = false, success: Bool = true,
        timestamp: Int64 = 1_700_000_000
    ) -> [String: Any] {
        let sender = incoming ? peer : owner
        let recipient = incoming ? owner : peer
        if kind == .giantsquid {
            let date = ISO8601DateFormatter()
                .string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
                .replacingOccurrences(of: "Z", with: ".000000Z")
            return ["id": "account-\(id)", "transfer": [
                "id": id, "amount": "12345", "timestamp": date, "success": success,
                "from": ["id": sender], "to": ["id": recipient], "extrinsicHash": id
            ]]
        }
        var node: [String: Any] = [
            "id": id, "address": owner, "extrinsicHash": id, "success": success,
            "transfer": ["amount": "12345", "from": sender, "to": recipient,
                         "fee": "25", "success": success]
        ]
        node["timestamp"] = kind == .subsquid ? String(timestamp * 1000) as Any : timestamp as Any
        return node
    }

    func reward(isReward: Bool = true) -> [String: Any] {
        var node: [String: Any] = [
            "id": "reward", "address": owner, "success": true,
            "reward": ["amount": "250", "isReward": isReward, "era": 19, "validator": peer]
        ]
        node["timestamp"] = kind == .subsquid ? "1700000000000" as Any : 1_700_000_000 as Any
        return node
    }
}
