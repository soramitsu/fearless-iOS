import Foundation
import SSFModels
import RobinHood
#if canImport(FearlessKeys)
    import FearlessKeys
#endif

enum AlchemyNFTOperationFactoryError: Error {
    case chainUnsupported(name: String)
    case wrongUrl
    case incorrectInputData
    case repeatedPage
}

final class AlchemyNFTOperationFactory {
    private var alchemyApiKey: String {
        #if DEBUG
            return ThirdPartyServicesApiKeysDebug.alchemyApiKey
        #else
            return ThirdPartyServicesApiKeys.alchemyApiKey
        #endif
    }

    private func request<Response: Decodable>(
        chain: ChainModel,
        endpoint: String,
        parameters: [URLQueryItem]
    ) -> BaseOperation<Response> {
        guard let ethereumChain = EthereumChain(rawValue: chain.chainId),
              let identifier = ethereumChain.alchemyChainIdentifier,
              let base = URL(string: "https://\(identifier).g.alchemy.com/nft/v3/") else {
            return BaseOperation.createWithError(AlchemyNFTOperationFactoryError.chainUnsupported(name: chain.name))
        }
        let endpointUrl = base.appendingPathComponent(alchemyApiKey).appendingPathComponent(endpoint)
        var components = URLComponents(url: endpointUrl, resolvingAgainstBaseURL: false)
        components?.queryItems = parameters
        guard let url = components?.url else {
            return BaseOperation.createWithError(AlchemyNFTOperationFactoryError.wrongUrl)
        }
        let requestFactory = BlockNetworkRequestFactory {
            var request = URLRequest(url: url)
            request.httpMethod = HttpMethod.get.rawValue
            return request
        }
        let resultFactory = AnyNetworkResultFactory<Response> { data, response, error in
            do {
                if let error {
                    throw error
                }
                if let response = response as? HTTPURLResponse, !(200 ..< 300).contains(response.statusCode) {
                    throw URLError(.badServerResponse)
                }
                guard let data else { throw AlchemyNFTOperationFactoryError.incorrectInputData }
                return try .success(JSONDecoder().decode(Response.self, from: data))
            } catch {
                return .failure(error)
            }
        }
        return NetworkOperation(requestFactory: requestFactory, resultFactory: resultFactory)
    }

    private func ownerParameters(
        address: String,
        excludeFilters: [NftCollectionFilter],
        pageKey: String?
    ) -> [URLQueryItem] {
        var parameters = [
            URLQueryItem(name: "owner", value: address),
            URLQueryItem(name: "withMetadata", value: "true")
        ]
        parameters += excludeFilters.map { URLQueryItem(name: "excludeFilters[]", value: $0.id) }
        if let pageKey {
            parameters.append(URLQueryItem(name: "pageKey", value: pageKey))
        }
        return parameters
    }

    func fetchNftsPage(
        chain: ChainModel, address: String, excludeFilters: [NftCollectionFilter], pageKey: String?
    ) -> BaseOperation<AlchemyOwnedNftsResponse> {
        request(chain: chain, endpoint: "getNFTsForOwner", parameters: ownerParameters(
            address: address, excludeFilters: excludeFilters, pageKey: pageKey
        ))
    }

    func fetchCollectionsPage(
        chain: ChainModel, address: String, excludeFilters: [NftCollectionFilter], pageKey: String?
    ) -> BaseOperation<AlchemyNftCollectionsResponse> {
        request(chain: chain, endpoint: "getContractsForOwner", parameters: ownerParameters(
            address: address, excludeFilters: excludeFilters, pageKey: pageKey
        ))
    }

    func fetchContractPage(chain: ChainModel, address: String, nextId: String?) -> BaseOperation<AlchemyNftsResponse> {
        var parameters = [URLQueryItem(name: "contractAddress", value: address),
                          URLQueryItem(name: "withMetadata", value: "true"), URLQueryItem(name: "limit", value: "100")]
        if let nextId {
            parameters.append(URLQueryItem(name: "startToken", value: nextId))
        }
        return request(chain: chain, endpoint: "getNFTsForContract", parameters: parameters)
    }

    func fetchOwnerResponse(
        chain: ChainModel,
        address: String,
        tokenId: String
    ) -> BaseOperation<AlchemyOwnersResponse?> {
        request(chain: chain, endpoint: "getOwnersForNFT", parameters: [
            URLQueryItem(name: "contractAddress", value: address), URLQueryItem(name: "tokenId", value: tokenId)
        ])
    }

    private func map<Input, Output>(
        _ operation: BaseOperation<Input>, transform: @escaping (Input) throws -> Output
    ) -> CompoundOperationWrapper<Output> {
        if case let .failure(error)? = operation.result {
            return CompoundOperationWrapper.createWithError(error)
        }
        let mapping = ClosureOperation { try transform(operation.extractNoCancellableResultData()) }
        mapping.addDependency(operation)
        return CompoundOperationWrapper(targetOperation: mapping, dependencies: [operation])
    }
}

extension AlchemyNFTOperationFactory: NFTOperationFactoryProtocol {
    func fetchNFTs(
        chain: ChainModel, address: String, excludeFilters: [NftCollectionFilter]
    ) -> CompoundOperationWrapper<[NFT]?> {
        let remote = fetchNftsPage(chain: chain, address: address, excludeFilters: excludeFilters, pageKey: nil)
        return map(remote) { $0.ownedNfts?.map { $0.nft(chain: chain) } }
    }

    func fetchCollections(
        chain: ChainModel, address: String, excludeFilters: [NftCollectionFilter]
    ) -> CompoundOperationWrapper<[NFTCollection]?> {
        let remote = fetchCollectionsPage(chain: chain, address: address, excludeFilters: excludeFilters, pageKey: nil)
        return map(remote) { $0.contracts?.map { $0.collection(chain: chain) } }
    }

    func fetchCollectionNfts(
        chain: ChainModel,
        address: String,
        nextId: String?
    ) -> CompoundOperationWrapper<NFTBatch?> {
        map(fetchContractPage(chain: chain, address: address, nextId: nextId)) {
            NFTBatch(nfts: $0.nfts?.map { $0.nft(chain: chain) }, nextTokenId: $0.nextToken)
        }
    }

    func fetchOwners(for chain: ChainModel, address: String, tokenId: String) -> CompoundOperationWrapper<[String]?> {
        map(fetchOwnerResponse(chain: chain, address: address, tokenId: tokenId)) { $0?.owners }
    }
}
