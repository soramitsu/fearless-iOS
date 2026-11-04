import Foundation

struct SubsquidCollatorAprResponse: Decodable {
    let stakers: [SubsquidCollatorAprInfo]
}

struct SubsquidCollatorAprInfo: Decodable, Equatable, CollatorAprInfoProtocol {
    enum CodingKeys: String, CodingKey {
        case apr24h
        case stashId
    }

    var stashId: String
    var apr24h: Double

    var apr: Double {
        apr24h
    }

    var collatorId: String {
        stashId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        stashId = try container.decode(String.self, forKey: .stashId)
        apr24h = try container.decode(Double.self, forKey: .apr24h)
    }
}

extension SubsquidCollatorAprResponse: CollatorAprResponse {
    var collatorAprInfos: [CollatorAprInfoProtocol] {
        stakers
    }
}
