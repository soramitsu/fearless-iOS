import Foundation
import RobinHood
import SSFUtils
import SoraFoundation
import SSFModels

enum ReefRewardOperationFactoryError: Error {
    case urlMissing
    case stakingTypeUnsupported
    case incorrectAddress
}

final class ReefRewardOperationFactory {
    private let url: URL?
    private let chain: ChainModel

    init(url: URL?, chain: ChainModel) {
        self.url = url
        self.chain = chain
    }

    private func prepareLastRoundsQuery() -> String {
        ""
    }

    private func prepareCollatorsAprQuery(collatorIds _: [String], roundId _: String) -> String {
        ""
    }

    /// The Reef indexer identifies accounts by their SS58 address and the response is decoded
    /// as a connection, so the query has to ask for `stakingsConnection` with that address.
    func prepareHistoryRequestForAddress(
        _ address: String,
        startTimestamp _: Int64?,
        endTimestamp _: Int64?
    ) throws -> String {
        let addressLiteral = try GraphQLQueryLiteral.string(address)

        return """
        query MyQuery {
                stakingsConnection(first: 20, orderBy: timestamp_DESC, where: {signer: {id_eq: \(addressLiteral)}}) {
                    edges {
                      node {
                        type
                        amount
                        timestamp
                        id
                        signer {
                          id
                        }
                      }
                    }
                  }
        }
        """
    }
}

extension ReefRewardOperationFactory: RewardOperationFactoryProtocol {
    func createLastRoundOperation() -> BaseOperation<String> {
        BaseOperation.createWithError(GiantsquidRewardOperationFactoryError.stakingTypeUnsupported)
    }

    func createAprOperation(
        for _: @escaping () throws -> [AccountId],
        dependingOn _: BaseOperation<String>
    ) -> BaseOperation<CollatorAprResponse> {
        BaseOperation.createWithError(GiantsquidRewardOperationFactoryError.stakingTypeUnsupported)
    }

    func createDelegatorRewardsOperation(
        address _: String,
        startTimestamp _: Int64?,
        endTimestamp _: Int64?
    ) -> BaseOperation<RewardHistoryResponseProtocol> {
        BaseOperation.createWithError(GiantsquidRewardOperationFactoryError.stakingTypeUnsupported)
    }

    func createHistoryOperation(
        address: String,
        startTimestamp: Int64?,
        endTimestamp: Int64?
    ) -> BaseOperation<RewardOrSlashResponse> {
        let requestFactory = BlockNetworkRequestFactory { [weak self] in
            guard let strongSelf = self else {
                throw CommonError.internal
            }

            let accountId = try AddressFactory.accountId(from: address, chain: strongSelf.chain)
            let indexerAddress = try AddressFactory.address(for: accountId, chain: strongSelf.chain)
            let queryString = try strongSelf.prepareHistoryRequestForAddress(
                indexerAddress,
                startTimestamp: startTimestamp,
                endTimestamp: endTimestamp
            )

            guard let url = self?.url else {
                throw SubqueryRewardOperationFactoryError.urlMissing
            }

            var request = URLRequest(url: url)

            let info = JSON.dictionaryValue(["query": JSON.stringValue(queryString)])
            request.httpBody = try JSONEncoder().encode(info)
            request.setValue(
                HttpContentType.json.rawValue,
                forHTTPHeaderField: HttpHeaderKey.contentType.rawValue
            )

            request.httpMethod = HttpMethod.post.rawValue
            return request
        }

        let resultFactory = AnyNetworkResultFactory<RewardOrSlashResponse> { data in
            let response = try JSONDecoder().decode(
                GraphQLResponse<ReefResponseData>.self,
                from: data
            )

            switch response {
            case let .errors(error):
                throw error
            case let .data(response):
                return response
            }
        }

        let operation = NetworkOperation(requestFactory: requestFactory, resultFactory: resultFactory)

        return operation
    }
}
