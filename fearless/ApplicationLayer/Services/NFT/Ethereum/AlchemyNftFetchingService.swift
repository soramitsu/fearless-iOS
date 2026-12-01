import Foundation
import SSFModels
import RobinHood

final class AlchemyNftFetchingService: BaseNftFetchingService {
    private let operationFactory: AlchemyNFTOperationFactory
    private let logger: LoggerProtocol

    init(
        operationFactory: AlchemyNFTOperationFactory,
        chainRepository: AnyDataProviderRepository<ChainModel>,
        operationQueue: OperationQueue,
        logger: LoggerProtocol
    ) {
        self.operationFactory = operationFactory
        self.logger = logger
        super.init(chainRepository: chainRepository, operationQueue: operationQueue)
    }

    private func execute<Value>(_ operation: BaseOperation<Value>) async throws -> Value {
        try await AlchemyNftOperationTask(operation: operation).execute(on: operationQueue)
    }

    private func pages<Value>(
        fetch: (String?) async throws -> (items: [Value], cursor: String?)
    ) async throws -> [Value] {
        do {
            var values: [Value] = []
            var pageKey: String?
            var seen: Set<String> = []
            repeat {
                try Task.checkCancellation()
                let page = try await fetch(pageKey)
                try Task.checkCancellation()
                values.append(contentsOf: page.items)
                pageKey = page.cursor.flatMap { $0.isEmpty ? nil : $0 }
                if let pageKey, !seen.insert(pageKey).inserted {
                    throw AlchemyNFTOperationFactoryError.repeatedPage
                }
            } while pageKey != nil
            return values
        } catch {
            try Task.checkCancellation()
            if error is CancellationError {
                throw error
            }
            logger.error("Unable to fetch Alchemy NFT pages")
            return []
        }
    }

    private func selectedChains(_ selection: [ChainModel]?) async throws -> [ChainModel] {
        try Task.checkCancellation()
        let supported = try await fetchSupportedChains()
        try Task.checkCancellation()
        guard let selection, selection.isNotEmpty else { return supported }
        return selection.filter { supported.contains($0) }
    }

    private func fetchNfts(
        chain: ChainModel, wallet: MetaAccountModel, filters: [NftCollectionFilter]
    ) async throws -> [NFT] {
        guard let address = wallet.fetch(for: chain.accountRequest())?.toAddress() else {
            throw AddressFactoryError.unexpectedAddress
        }
        return try await pages { pageKey in
            let response = try await self.execute(self.operationFactory.fetchNftsPage(
                chain: chain, address: address, excludeFilters: filters, pageKey: pageKey
            ))
            return (response.ownedNfts?.map { $0.nft(chain: chain) } ?? [], response.pageKey)
        }
    }

    private func fetchCollectionNfts(
        for chain: ChainModel,
        address: String,
        nextId: String?
    ) async throws -> NFTBatch? {
        try await withCheckedThrowingContinuation { [weak self] continuation in
            guard let strongSelf = self else {
                continuation.resume(with: .success(NFTBatch(nfts: [], nextTokenId: nil)))
                return
            }

            let fetchNftsOperation = strongSelf.operationFactory.fetchCollectionNfts(
                chain: chain,
                address: address,
                nextId: nextId
            )

            fetchNftsOperation.targetOperation.completionBlock = { [weak self] in
                do {
                    let nftBatch = try fetchNftsOperation.targetOperation.extractNoCancellableResultData()
                    continuation.resume(with: .success(nftBatch))
                } catch {
                    self?.logger.error(error.localizedDescription)
                    // An empty batch without a next token reads as the collection's last page, so a failed
                    // page is reported as a failure: the collection screen asks for it again on the next scroll.
                    continuation.resume(with: .failure(error))
                }
            }

            self?.operationQueue.addOperations(fetchNftsOperation.allOperations, waitUntilFinished: false)
        }
        return try await pages { pageKey in
            let response = try await self.execute(self.operationFactory.fetchCollectionsPage(
                chain: chain, address: address, excludeFilters: filters, pageKey: pageKey
            ))
            return (response.contracts?.map { $0.collection(chain: chain) } ?? [], response.pageKey)
        }
    }
}

extension AlchemyNftFetchingService: NFTFetchingServiceProtocol {
    func fetchNfts(
        for wallet: MetaAccountModel, excludeFilters: [NftCollectionFilter], chains: [ChainModel]?
    ) async throws -> [NFT] {
        let selected = try await selectedChains(chains)
        return try await withThrowingTaskGroup(of: [NFT].self) { group in
            for chain in selected {
                group.addTask { try await self.fetchNfts(chain: chain, wallet: wallet, filters: excludeFilters) }
            }
            var result: [NFT] = []
            for try await page in group {
                result.append(contentsOf: page)
            }
            try Task.checkCancellation()
            return result
        }
    }

    func fetchCollections(
        for wallet: MetaAccountModel, excludeFilters: [NftCollectionFilter], chains: [ChainModel]?
    ) async throws -> [NFTCollection] {
        let selected = try await selectedChains(chains)
        return try await withThrowingTaskGroup(of: [NFTCollection].self) { group in
            for chain in selected {
                group.addTask { try await self.fetchCollections(chain: chain, wallet: wallet, filters: excludeFilters) }
            }
            var result: [NFTCollection] = []
            for try await page in group {
                result.append(contentsOf: page)
            }
            try Task.checkCancellation()
            return result
        }
    }

    func fetchCollectionNfts(collectionAddress: String, chain: ChainModel, nextId: String?) async throws -> NFTBatch {
        do {
            let response = try await execute(operationFactory.fetchContractPage(
                chain: chain, address: collectionAddress, nextId: nextId
            ))
            try Task.checkCancellation()
            return NFTBatch(nfts: response.nfts?.map { $0.nft(chain: chain) }, nextTokenId: response.nextToken)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError {
                throw error
            }
            logger.error("Unable to fetch Alchemy NFT contract page")
            return NFTBatch(nfts: [], nextTokenId: nil)
        }
    }

    func fetchOwners(for address: String, tokenId: String, chain: ChainModel) async throws -> [String] {
        do {
            let response = try await execute(operationFactory.fetchOwnerResponse(
                chain: chain, address: address, tokenId: tokenId
            ))
            try Task.checkCancellation()
            return response?.owners ?? []
        } catch {
            try Task.checkCancellation()
            if error is CancellationError {
                throw error
            }
            logger.error("Unable to fetch Alchemy NFT owners")
            return []
        }
    }
}
