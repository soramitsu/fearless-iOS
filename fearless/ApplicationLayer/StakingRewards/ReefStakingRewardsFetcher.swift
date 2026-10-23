import Foundation
import SSFModels
import SSFNetwork

struct ReefStakingPageReponse {
    let result: [RewardOrSlashData]
    let isLastPage: Bool
    let endCursor: String?
}

enum ReefStakingPaginationError: Error {
    case invalidPage
    case limitExceeded
}

final class ReefStakingRewardsFetcher {
    static let pageSize: Int = 50
    static let maxPages: Int = 1000
    static let maxDuration: TimeInterval = 60
    private let chain: ChainModel

    init(chain: ChainModel) {
        self.chain = chain
    }

    /// The indexer numbers edges from 1 and `endCursor` is the number of the last edge of the page,
    /// so the first page is requested without a cursor and every later page continues from the
    /// cursor the indexer returned. Counting the rewards received so far instead would skip the
    /// newest reward on the first page and repeat one reward on each following page.
    func queryString(address: String, cursor: String?) throws -> String {
        let addressLiteral = try GraphQLQueryLiteral.string(address)
        let cursorLiteral = try GraphQLQueryLiteral.string(cursor)

        return """
        query MyQuery {
                stakingsConnection(orderBy: timestamp_DESC, where: {signer: {id_eq: \(addressLiteral)}}, first: \(Self.pageSize), after: \(cursorLiteral)) {
                    edges {
                      node {
                        id
                        type
                        amount
                        timestamp
                        signer {
                          id
                        }
                      }
                    }
                    totalCount
                    pageInfo {
                      endCursor
                      hasNextPage
                    }
                  }
        }
        """
    }

    private func loadPage(
        address: String,
        cursor: String?
    ) async throws -> ReefStakingPageReponse {
        guard let blockExplorer = chain.externalApi?.staking else {
            throw StakingRewardsFetcherError.missingBlockExplorer(chain: chain.name)
        }

        let request = try StakingRewardsRequest(
            baseURL: blockExplorer.url,
            query: queryString(address: address, cursor: cursor)
        )
        let worker = NetworkWorkerDefault()
        let response: GraphQLResponse<ReefResponseData> = try await worker.performRequest(with: request)

        switch response {
        case let .data(data):
            guard let pageInfo = data.stakingsConnection?.pageInfo,
                  let hasNextPage = pageInfo.hasNextPage else {
                throw ReefStakingPaginationError.invalidPage
            }

            return ReefStakingPageReponse(
                result: data.data,
                isLastPage: !hasNextPage,
                endCursor: pageInfo.endCursor
            )
        case let .errors(error):
            throw error
        }
    }

    /// Collects every page or fails; a partial list is never returned. The indexer is a third
    /// party, so the walk is bounded in pages and time, must advance on every page, and rejects
    /// pages that are oversized, repeat a reward, or repeat a cursor.
    static func collectPages(
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        fetchPage: (String?) async throws -> ReefStakingPageReponse
    ) async throws -> [RewardOrSlashData] {
        let start = now()
        var rewards: [RewardOrSlashData] = []
        var seenIdentifiers = Set<String>()
        var seenCursors = Set<String>()
        var cursor: String?

        for _ in 0 ..< maxPages {
            try Task.checkCancellation()
            guard now() - start < maxDuration else { throw ReefStakingPaginationError.limitExceeded }

            let page = try await fetchPage(cursor)
            guard page.result.count <= pageSize else { throw ReefStakingPaginationError.invalidPage }

            for reward in page.result {
                guard !reward.identifier.isEmpty, seenIdentifiers.insert(reward.identifier).inserted else {
                    throw ReefStakingPaginationError.invalidPage
                }
            }
            rewards.append(contentsOf: page.result)

            if page.isLastPage { return rewards }

            guard !page.result.isEmpty,
                  let nextCursor = page.endCursor,
                  !nextCursor.isEmpty,
                  seenCursors.insert(nextCursor).inserted else {
                throw ReefStakingPaginationError.invalidPage
            }
            cursor = nextCursor
        }

        throw ReefStakingPaginationError.limitExceeded
    }
}

extension ReefStakingRewardsFetcher: StakingRewardsFetcher {
    func fetchAllRewards(
        address: String,
        startTimestamp _: Int64?,
        endTimestamp _: Int64?
    ) async throws -> [RewardOrSlashData] {
        try await Self.collectPages { cursor in
            try await self.loadPage(address: address, cursor: cursor)
        }
    }
}
