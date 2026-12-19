import Foundation
import RobinHood

import IrohaCrypto
import SSFUtils
import SSFModels
import SSFRuntimeCodingService

class SubqueryHistoryOperationFactory {
    private let txStorage: AnyDataProviderRepository<TransactionHistoryItem>
    private let chainRegistry: ChainRegistryProtocol

    init(
        txStorage: AnyDataProviderRepository<TransactionHistoryItem>,
        chainRegistry: ChainRegistryProtocol
    ) {
        self.txStorage = txStorage
        self.chainRegistry = chainRegistry
    }

    private static let recentHistoryHosts: Set<String> = [
        "subquery-history-kusama-ah-prod.novasama-tech.org",
        "subquery-history-astar-prod.novasama-tech.org",
        "subquery-history-hydra-prod.novasama-tech.org",
        "subquery-history-bifrost-polkadot-prod.novasama-tech.org"
    ]

    static func historyOperations(
        address: String,
        pagination: Pagination,
        url: URL,
        filters: [WalletTransactionHistoryFilter],
        now: Date = Date()
    ) -> CompoundOperationWrapper<SubqueryHistoryData> {
        let full = createOperation(address: address, pagination: pagination, url: url, filters: filters)
        guard pagination.context == nil, pagination.count > 0, url.scheme == "https",
              let host = url.host, recentHistoryHosts.contains(host) else {
            return CompoundOperationWrapper(targetOperation: full)
        }

        // A recent window avoids expensive unbounded lookups for very active accounts.
        // A short page might omit older activity, so reuse only a full, pageable result.
        let recent = createOperation(
            address: address, pagination: pagination, url: url, filters: filters,
            since: Int64(now.timeIntervalSince1970) - 86_400
        )
        full.addDependency(recent)
        full.configurationBlock = { [weak full] in
            guard case let .success(page)? = recent.result,
                  page.historyElements.nodes.count == pagination.count,
                  page.historyElements.pageInfo.endCursor?.isEmpty == false else { return }
            // RobinHood checks for an existing result before starting a network request.
            full?.result = .success(page)
        }
        return CompoundOperationWrapper(targetOperation: full, dependencies: [recent])
    }

    private static func createOperation(
        address: String,
        pagination: Pagination,
        url: URL,
        filters: [WalletTransactionHistoryFilter],
        since: Int64? = nil
    ) -> BaseOperation<SubqueryHistoryData> {
        let queryString = prepareQueryForAddress(
            address,
            count: pagination.count,
            cursor: pagination.context?["endCursor"],
            filters: filters,
            since: since
        )

        let requestFactory = BlockNetworkRequestFactory {
            var request = URLRequest(url: url)
            if since != nil { request.timeoutInterval = 6 }

            let info = JSON.dictionaryValue(["query": JSON.stringValue(queryString)])
            request.httpBody = try JSONEncoder().encode(info)
            request.setValue(
                HttpContentType.json.rawValue,
                forHTTPHeaderField: HttpHeaderKey.contentType.rawValue
            )

            request.httpMethod = HttpMethod.post.rawValue
            return request
        }

        let resultFactory = AnyNetworkResultFactory<SubqueryHistoryData> { data in
            let response = try JSONDecoder().decode(
                GraphQLResponse<SubqueryHistoryData>.self,
                from: data
            )

            switch response {
            case let .errors(error):
                throw error
            case let .data(response):
                return response
            }
        }

        let operation = NetworkOperation(
            requestFactory: requestFactory,
            resultFactory: resultFactory
        )

        return operation
    }

    private func prepareExtrinsicInclusionFilter() -> String {
        """
        {
          or: [
            {
                  extrinsic: {isNull: true}
            },
            {
              not: {
                and: [
                    {
                      extrinsic: { contains: {module: "balances"} } ,
                        or: [
                         { extrinsic: {contains: {call: "transfer"} } },
                         { extrinsic: {contains: {call: "transferKeepAlive"} } },
                         { extrinsic: {contains: {call: "forceTransfer"} } },
                      ]
                    }
                ]
               }
            }
          ]
        }
        """
    }

    private static func prepareFilter(
        filters: [WalletTransactionHistoryFilter]
    ) -> String {
        var filterStrings: [String] = []

        if !filters.contains(where: { $0.type == .other && $0.selected }) {
            filterStrings.append("{extrinsic: { isNull: true }}")
        }

        if !filters.contains(where: { $0.type == .reward && $0.selected }) {
            filterStrings.append("{reward: { isNull: true }}")
        }

        if !filters.contains(where: { $0.type == .transfer && $0.selected }) {
            filterStrings.append("{transfer: { isNull: true }}")
        }

        return filterStrings.joined(separator: ",")
    }

    private static func prepareQueryForAddress(
        _ address: String,
        count: Int,
        cursor: String?,
        filters: [WalletTransactionHistoryFilter],
        since: Int64?
    ) -> String {
        let after = cursor.map { "\"\($0)\"" } ?? "null"
        let window = since.map { "timestamp: {greaterThan: \"\($0)\"}," } ?? ""
        let filterString = prepareFilter(filters: filters)
        return """
        {
            historyElements(
                 after: \(after),
                 first: \(count),
                 orderBy: TIMESTAMP_DESC,
                 filter: {
                     address: { equalTo: \"\(address)\"},
                     \(window)
                     and: [
                        \(filterString)
                     ]
                 }
             ) {
                 pageInfo {
                     startCursor,
                     endCursor
                 },
                 nodes {
                     id
                     timestamp
                     address
                     reward
                     extrinsic
                     transfer
                 }
             }
        }
        """
    }

    private func createHistoryMergeOperation(
        dependingOn remoteOperation: BaseOperation<WalletRemoteHistoryData>?,
        localOperation: BaseOperation<[TransactionHistoryItem]>?,
        asset: AssetModel,
        chain: ChainModel,
        address: String
    ) -> BaseOperation<TransactionHistoryMergeResult> {
        ClosureOperation {
            let remoteTransactions = try remoteOperation?.extractNoCancellableResultData().historyItems ?? []

            if let localTransactions = try localOperation?.extractNoCancellableResultData(),
               !localTransactions.isEmpty {
                let manager = TransactionHistoryMergeManager(
                    address: address,
                    chain: chain,
                    asset: asset
                )
                return manager.merge(
                    subscanItems: remoteTransactions,
                    localItems: localTransactions
                )
            } else {
                let transactions: [AssetTransactionData] = remoteTransactions.map { item in
                    item.createTransactionForAddress(
                        address,
                        chain: chain,
                        asset: asset
                    )
                }

                return TransactionHistoryMergeResult(
                    historyItems: transactions,
                    identifiersToRemove: []
                )
            }
        }
    }

    private func createSubqueryHistoryMergeOperation(
        dependingOn remoteOperation: BaseOperation<SubqueryHistoryData>?,
        runtimeOperation: BaseOperation<RuntimeCoderFactoryProtocol>,
        localOperation: BaseOperation<[TransactionHistoryItem]>?,
        asset: AssetModel,
        chain: ChainModel,
        address: String
    ) -> BaseOperation<TransactionHistoryMergeResult> {
        let chainAsset = ChainAsset(chain: chain, asset: asset)
        return ClosureOperation {
            let history = try remoteOperation?.extractNoCancellableResultData().historyElements
            let remoteTransactions = history?.transactionNodes ?? []
            let filteredTransactions = try remoteTransactions.filter { transaction in
                var assetId: String?

                if let transfer = transaction.transfer {
                    assetId = transfer.assetId
                } else if let reward = transaction.reward {
                    assetId = reward.assetId
                } else if let extrinsic = transaction.extrinsic {
                    assetId = extrinsic.assetId
                }

                let substrateType = chainAsset.chainAssetType
                let isNormalType = substrateType == .normal

                if !isNormalType, assetId == nil {
                    return false
                }

                if isNormalType, assetId != nil {
                    return false
                }

                if isNormalType, assetId == nil {
                    return true
                }

                guard let assetId = assetId else {
                    return false
                }

                let assetIdBytes = try Data(hexStringSSF: assetId)
                let encoder = try runtimeOperation.extractNoCancellableResultData().createEncoder()
                guard let currencyId = chainAsset.currencyId else {
                    return false
                }

                guard let type = try runtimeOperation.extractNoCancellableResultData().metadata.schema?.types
                    .first(where: { $0.type.path.contains("CurrencyId") })?
                    .type
                    .path
                    .joined(separator: "::")
                else {
                    return false
                }
                try encoder.append(currencyId, ofType: type)
                let currencyIdBytes = try encoder.encode()

                return currencyIdBytes == assetIdBytes
            }

            if let localTransactions = try localOperation?.extractNoCancellableResultData(),
               !localTransactions.isEmpty {
                let manager = TransactionHistoryMergeManager(
                    address: address,
                    chain: chain,
                    asset: asset
                )
                return manager.merge(
                    subscanItems: filteredTransactions,
                    localItems: localTransactions
                )
            } else {
                let transactions: [AssetTransactionData] = filteredTransactions.map { item in
                    item.createTransactionForAddress(
                        address,
                        chain: chain,
                        asset: asset
                    )
                }

                return TransactionHistoryMergeResult(
                    historyItems: transactions,
                    identifiersToRemove: []
                )
            }
        }
    }

    private func createHistoryMapOperation(
        dependingOn mergeOperation: BaseOperation<TransactionHistoryMergeResult>,
        remoteOperation: BaseOperation<WalletRemoteHistoryData>
    ) -> BaseOperation<AssetTransactionPageData?> {
        ClosureOperation {
            let mergeResult = try mergeOperation.extractNoCancellableResultData()
            let newHistoryContext = try remoteOperation.extractNoCancellableResultData().context

            return AssetTransactionPageData(
                transactions: mergeResult.historyItems,
                context: !newHistoryContext.isComplete ? newHistoryContext.toContext() : nil
            )
        }
    }

    private func createSubqueryHistoryMapOperation(
        dependingOn mergeOperation: BaseOperation<TransactionHistoryMergeResult>,
        remoteOperation: BaseOperation<SubqueryHistoryData>
    ) -> BaseOperation<AssetTransactionPageData?> {
        ClosureOperation {
            let mergeResult = try mergeOperation.extractNoCancellableResultData()
            let remoteData = try remoteOperation.extractNoCancellableResultData()

            return AssetTransactionPageData(
                transactions: mergeResult.historyItems,
                context: remoteData.historyElements.pageInfo.toContext()
            )
        }
    }
}

extension SubqueryHistoryOperationFactory: HistoryOperationFactoryProtocol {
    func fetchTransactionHistoryOperation(
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        filters: [WalletTransactionHistoryFilter],
        pagination: Pagination
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        guard let runtimeService = chainRegistry.getRuntimeProvider(for: chain.chainId) else {
            return CompoundOperationWrapper.createWithError(RuntimeProviderError.providerUnavailable)
        }
        let runtimeOperation = runtimeService.fetchCoderFactoryOperation()

        let historyContext = TransactionHistoryContext(
            context: pagination.context ?? [:],
            defaultRow: pagination.count
        ).byApplying(filters: filters)

        guard !historyContext.isComplete else {
            let pageData = AssetTransactionPageData(
                transactions: [],
                context: nil
            )

            let operation = BaseOperation<AssetTransactionPageData?>()
            operation.result = .success(pageData)
            return CompoundOperationWrapper(targetOperation: operation)
        }

        let remote: CompoundOperationWrapper<SubqueryHistoryData>

        if let baseUrl = chain.externalApi?.history?.url {
            remote = Self.historyOperations(
                address: address,
                pagination: pagination,
                url: baseUrl,
                filters: filters
            )
        } else {
            let result = SubqueryHistoryData(historyElements: SubqueryHistoryData.HistoryElements(pageInfo: SubqueryPageInfo(startCursor: nil, endCursor: nil, hasNextPage: nil), nodes: []))
            remote = CompoundOperationWrapper(targetOperation: BaseOperation.createWithResult(result))
        }

        let remoteHistoryOperation = remote.targetOperation
        var dependencies = remote.allOperations + [runtimeOperation]

        let localFetchOperation: BaseOperation<[TransactionHistoryItem]>?

        if pagination.context == nil {
            let operation = txStorage.fetchAllOperation(with: RepositoryFetchOptions())
            dependencies.append(operation)

            operation.addDependency(remoteHistoryOperation)

            localFetchOperation = operation
        } else {
            localFetchOperation = nil
        }

        let mergeOperation = createSubqueryHistoryMergeOperation(
            dependingOn: remoteHistoryOperation,
            runtimeOperation: runtimeOperation,
            localOperation: localFetchOperation,
            asset: asset,
            chain: chain,
            address: address
        )

        dependencies.forEach { mergeOperation.addDependency($0) }

        dependencies.append(mergeOperation)

        if pagination.context == nil {
            let clearOperation = txStorage.saveOperation({ [] }, {
                let mergeResult = try mergeOperation
                    .extractResultData(throwing: BaseOperationError.parentOperationCancelled)
                return mergeResult.identifiersToRemove
            })

            dependencies.append(clearOperation)
            clearOperation.addDependency(mergeOperation)
        }

        let mapOperation = createSubqueryHistoryMapOperation(
            dependingOn: mergeOperation,
            remoteOperation: remoteHistoryOperation
        )

        dependencies.forEach { mapOperation.addDependency($0) }

        return CompoundOperationWrapper(
            targetOperation: mapOperation,
            dependencies: dependencies
        )
    }
}
