import Foundation
import IrohaCrypto
import RobinHood
import SSFModels
import SSFUtils
#if canImport(FearlessKeys)
    import FearlessKeys
#endif

final class OklinkHistoryOperationFactory {
    static func validateEndpoint(_ url: URL) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "https", components.host == "www.oklink.com",
              components.port == nil || components.port == 443,
              components.user == nil, components.password == nil, components.fragment == nil,
              components.percentEncodedPath == "/api/v5/explorer/address/transaction-list" else {
            throw OklinkHistoryError.invalidEndpoint
        }
    }

    private static let session = URLSession(
        configuration: .ephemeral,
        delegate: TonAPINoRedirectDelegate(),
        delegateQueue: nil
    )

    private func createOperation(
        address: String,
        url: URL,
        chainAsset: ChainAsset
    ) -> BaseOperation<OklinkHistoryResponse> {
        do {
            try Self.validateEndpoint(url)
        } catch {
            return BaseOperation.createWithError(error)
        }
        var urlComponents = URLComponents(string: url.absoluteString)
        var queryItems = urlComponents?.queryItems ?? []
        queryItems.append(URLQueryItem(name: "address", value: address))
        queryItems.append(URLQueryItem(name: "symbol", value: chainAsset.asset.symbol))

        switch chainAsset.asset.ethereumType {
        case .erc20:
            queryItems.append(URLQueryItem(name: "protocolType", value: "token_20"))
        case .bep20, .normal, .none:
            break
        }

        urlComponents?.queryItems = queryItems

        guard let urlWithParameters = urlComponents?.url else {
            return BaseOperation.createWithError(SubqueryHistoryOperationFactoryError.urlMissing)
        }

        let requestFactory = BlockNetworkRequestFactory {
            var request = URLRequest(url: urlWithParameters)
            request.httpMethod = HttpMethod.get.rawValue

            var apiKey: String
            #if DEBUG
                apiKey = BlockExplorerApiKeysDebug.oklinkApiKey
            #else
                apiKey = BlockExplorerApiKeys.oklinkApiKey
            #endif
            request.setValue(apiKey, forHTTPHeaderField: "Ok-Access-Key")

            return request
        }

        let resultFactory = AnyNetworkResultFactory<OklinkHistoryResponse> { data, response, error in
            do {
                if let error {
                    return .failure(error)
                }
                guard let response = response as? HTTPURLResponse,
                      (200 ... 299).contains(response.statusCode) else {
                    throw OklinkHistoryError.invalidHTTPResponse
                }
                guard let data else {
                    return .failure(SubqueryHistoryOperationFactoryError.incorrectInputData)
                }
                let decoded = try JSONDecoder().decode(OklinkHistoryResponse.self, from: data)
                _ = try decoded.validatedData()
                return .success(decoded)
            } catch {
                return .failure(error)
            }
        }

        let operation = NetworkOperation(
            requestFactory: requestFactory,
            resultFactory: resultFactory
        )
        operation.networkSession = Self.session
        return operation
    }

    private func createMapOperation(
        dependingOn remoteOperation: BaseOperation<OklinkHistoryResponse>,
        address: String,
        asset: AssetModel,
        chain: ChainModel
    ) -> BaseOperation<AssetTransactionPageData?> {
        ClosureOperation {
            let response = try remoteOperation.extractNoCancellableResultData()
            let remoteTransactions = try response.validatedData().first?.transactionLists

            let transactions = remoteTransactions?
                .filter { asset.ethereumType == .normal ? true : $0.tokenContractAddress.lowercased() == asset.id.lowercased() }
                .sorted(by: { $0.transactionTime > $1.transactionTime })
                .compactMap {
                    AssetTransactionData.createTransaction(from: $0, address: address, chain: chain, asset: asset)
                }.filter { $0.amount.decimalValue > 0 } ?? []

            return AssetTransactionPageData(transactions: transactions)
        }
    }
}

extension OklinkHistoryOperationFactory: HistoryOperationFactoryProtocol {
    func fetchTransactionHistoryOperation(
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        filters _: [WalletTransactionHistoryFilter],
        pagination _: Pagination
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        guard let baseUrl = chain.externalApi?.history?.url else {
            return CompoundOperationWrapper.createWithError(SubqueryHistoryOperationFactoryError.urlMissing)
        }

        let remoteOperation = createOperation(
            address: address,
            url: baseUrl,
            chainAsset: ChainAsset(chain: chain, asset: asset)
        )

        let mapOperation = createMapOperation(
            dependingOn: remoteOperation,
            address: address,
            asset: asset,
            chain: chain
        )

        mapOperation.addDependency(remoteOperation)

        return CompoundOperationWrapper(targetOperation: mapOperation, dependencies: [remoteOperation])
    }
}

struct OklinkHistoryResponse: Codable {
    let code, msg: String
    let data: [OklinkData]

    func validatedData() throws -> [OklinkData] {
        guard code == "0" else {
            throw OklinkHistoryError.providerRejected
        }
        return data
    }
}

enum OklinkHistoryError: Error, Equatable {
    case invalidEndpoint
    case invalidHTTPResponse
    case providerRejected
}

struct OklinkData: Codable {
    let page, limit, totalPage, chainFullName: String
    let chainShortName: String
    let transactionLists: [OklinkTransactionItem]
}

struct OklinkTransactionItem: Codable {
    let txID, methodID, blockHash, height: String
    let transactionTime, from, to: String
    let isFromContract, isToContract: Bool
    let amount, transactionSymbol, txFee, state: String
    let tokenID, tokenContractAddress, challengeStatus, l1OriginHash: String

    enum CodingKeys: String, CodingKey {
        case txID = "txId"
        case methodID = "methodId"
        case blockHash, height, transactionTime, from, to, isFromContract, isToContract, amount, transactionSymbol, txFee, state
        case tokenID = "tokenId"
        case tokenContractAddress, challengeStatus, l1OriginHash
    }
}
