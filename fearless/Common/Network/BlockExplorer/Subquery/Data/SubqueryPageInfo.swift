import Foundation

struct SubqueryPageInfo: Decodable {
    let startCursor: String?
    let endCursor: String?
    let hasNextPage: Bool?

    func toContext() -> [String: String]? {
        if hasNextPage == false || endCursor?.isEmpty != false {
            return nil
        }
        var context: [String: String] = [:]
        if let startCursor = startCursor {
            context["startCursor"] = startCursor
        }

        if let endCursor = endCursor {
            context["endCursor"] = endCursor
        }

        return context
    }
}
