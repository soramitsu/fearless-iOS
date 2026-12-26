import Foundation
import SSFModels
import RobinHood

final class ViscanHistoryOperationFactory {
    private func createOperation(
        address: String,
        url: URL,
        offset: Int,
        limit: Int
    ) -> BaseOperation<ViscanHistoryResponse> {
        let requestFactory = BlockNetworkRequestFactory {
            var url = url
                .appendingPathComponent("transaction")
                .appendingPathComponent("list")

            var urlComponents = URLComponents(string: url.absoluteString)
            let queryItems = [
                URLQueryItem(name: "account", value: address),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "limit", value: String(limit))
            ]
            urlComponents?.queryItems = queryItems

            guard let urlWithParameters = urlComponents?.url else {
                return URLRequest(url: url)
            }

            url = urlWithParameters

            var request = URLRequest(url: url)
            request.httpMethod = HttpMethod.get.rawValue

            return request
        }

        let resultFactory = AnyNetworkResultFactory<ViscanHistoryResponse> { data, response, error in

            if let error { return .failure(error) }
            guard let http = response as? HTTPURLResponse, (200 ..< 300).contains(http.statusCode), let data else {
                return .failure(SubqueryHistoryOperationFactoryError.incorrectInputData)
            }
            return Result { try GithubJSONDecoder().decode(ViscanHistoryResponse.self, from: data) }
        }

        let operation = NetworkOperation(
            requestFactory: requestFactory,
            resultFactory: resultFactory
        )

        return operation
    }

    private func createMapOperation(
        dependingOn remoteOperation: BaseOperation<ViscanHistoryResponse>,
        address: String,
        asset: AssetModel,
        chain: ChainModel,
        offset: Int
    ) -> BaseOperation<AssetTransactionPageData?> {
        ClosureOperation {
            let page = try remoteOperation.extractNoCancellableResultData()

            let transactions = page.data
                .map {
                    AssetTransactionData.createTransaction(from: $0, address: address, chain: chain, asset: asset)
                }
                .sorted(by: { $0.timestamp > $1.timestamp })

            let nextOffset = offset + transactions.count
            let context = !transactions.isEmpty && nextOffset < page.total ? ["offset": String(nextOffset)] : nil
            return AssetTransactionPageData(transactions: transactions, context: context)
        }
    }
}

extension ViscanHistoryOperationFactory: HistoryOperationFactoryProtocol {
    func fetchTransactionHistoryOperation(
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        filters _: [WalletTransactionHistoryFilter],
        pagination: Pagination
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        guard let baseUrl = chain.externalApi?.history?.url else {
            return CompoundOperationWrapper.createWithError(SubqueryHistoryOperationFactoryError.urlMissing)
        }

        let offsetValue = pagination.context?["offset"] ?? "0"
        guard asset.isUtility, let offset = Int(offsetValue), offset >= 0, pagination.count >= 1,
              offset <= Int.max - pagination.count else {
            return CompoundOperationWrapper.createWithError(SubqueryHistoryOperationFactoryError.incorrectInputData)
        }
        let remoteOperation = createOperation(
            address: address,
            url: baseUrl,
            offset: offset,
            limit: pagination.count
        )

        let mapOperation = createMapOperation(
            dependingOn: remoteOperation,
            address: address,
            asset: asset,
            chain: chain,
            offset: offset
        )

        mapOperation.addDependency(remoteOperation)

        return CompoundOperationWrapper(targetOperation: mapOperation, dependencies: [remoteOperation])
    }
}
