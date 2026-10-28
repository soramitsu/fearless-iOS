import Foundation
import SSFModels
import SSFNetwork

struct ReefStakingPageReponse {
    let result: [RewardOrSlashData]
    let isLastPage: Bool
}

enum ReefStakingPaginationError: Error {
    case invalidPage
    case limitExceeded
}

final class ReefStakingRewardsFetcher {
    static let pageSize: Int = 50
    private let chain: ChainModel

    init(chain: ChainModel) {
        self.chain = chain
    }

    func queryString(address: String, offset: Int) -> String {
        """
        query MyQuery {
                stakingsConnection(orderBy: timestamp_DESC, where: {signer: {id_eq: "\(address)"}}, first: \(Self.pageSize), after: "\(offset)") {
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
                  }
        }
        """
    }

    private func loadNewRewards(
        address: String,
        offset: Int
    ) async throws -> ReefStakingPageReponse {
        guard let blockExplorer = chain.externalApi?.staking else {
            throw StakingRewardsFetcherError.missingBlockExplorer(chain: chain.name)
        }

        let request = try StakingRewardsRequest(
            baseURL: blockExplorer.url,
            query: queryString(address: address, offset: max(1, offset))
        )
        let worker = NetworkWorkerDefault()
        let response: GraphQLResponse<ReefResponseData> = try await worker.performRequest(with: request)

        switch response {
        case let .data(data):
            guard let connection = data.stakingsConnection, let totalCount = connection.totalCount,
                  totalCount >= 0 else { throw ReefStakingPaginationError.invalidPage }
            let isLastPage = totalCount <= offset + data.data.count

            return ReefStakingPageReponse(
                result: data.data,
                isLastPage: isLastPage
            )
        case let .errors(error):
            throw error
        }
    }

    static func collectPages(
        now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        fetchPage: (Int) async throws -> ReefStakingPageReponse
    ) async throws -> [RewardOrSlashData] {
        let start = now()
        var rewards: [RewardOrSlashData] = []
        var seenIdentifiers = Set<String>()
        for _ in 0 ..< 1000 {
            try Task.checkCancellation()
            guard now() - start < 60 else { throw ReefStakingPaginationError.limitExceeded }
            let page = try await fetchPage(rewards.count)
            guard page.result.count <= pageSize, page.isLastPage || !page.result.isEmpty else {
                throw ReefStakingPaginationError.invalidPage
            }
            for reward in page.result {
                guard !reward.identifier.isEmpty, seenIdentifiers.insert(reward.identifier).inserted else {
                    throw ReefStakingPaginationError.invalidPage
                }
            }
            rewards.append(contentsOf: page.result)
            if page.isLastPage { return rewards }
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
        try await Self.collectPages { offset in
            try await self.loadNewRewards(address: address, offset: offset)
        }
    }
}
