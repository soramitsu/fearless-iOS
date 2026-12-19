import Foundation

struct SubqueryHistoryData: Decodable {
    struct HistoryElements: Decodable {
        let pageInfo: SubqueryPageInfo
        let nodes: [SubqueryHistoryElement]

        // Some indexers also return events with no wallet transaction payload.
        // Keep their page cursor, but never turn these rows into pending transfers.
        var transactionNodes: [SubqueryHistoryElement] {
            nodes.filter { $0.transfer != nil || $0.reward != nil || $0.extrinsic != nil }
        }
    }

    let historyElements: HistoryElements
}
