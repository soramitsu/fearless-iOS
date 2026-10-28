import Foundation
import Web3
import Web3ContractABI
import Web3PromiseKit
import SSFModels

final actor EthereumRemoteBalanceFetching {
    private let chainRegistry: ChainRegistryProtocol
    private let repositoryWrapper: BalanceRepositoryCacheWrapper

    init(
        chainRegistry: ChainRegistryProtocol,
        repositoryWrapper: BalanceRepositoryCacheWrapper
    ) {
        self.chainRegistry = chainRegistry
        self.repositoryWrapper = repositoryWrapper
    }

    private func fetchETHBalance(for chainAsset: ChainAsset, address: String) async throws -> AccountInfo? {
        guard let connection = chainRegistry.getEthereumConnection(for: chainAsset.chain.chainId) else {
            throw ChainRegistryError.connectionUnavailable
        }
        let ethereumAddress = try EthereumAddress(rawAddress: address.hexToBytes())

        return try await balanceResult { complete in
            connection.getBalance(address: ethereumAddress, block: .latest) { response in
                if let balance = response.result {
                    complete(.success(AccountInfo(ethBalance: balance.quantity)))
                } else if let error = response.error {
                    complete(.failure(error))
                } else {
                    complete(.success(nil))
                }
            }
        }
    }

    private func fetchERC20Balance(for chainAsset: ChainAsset, address: String) async throws -> AccountInfo? {
        guard let connection = chainRegistry.getEthereumConnection(for: chainAsset.chain.chainId) else {
            throw ChainRegistryError.connectionUnavailable
        }

        let contractAddress = try EthereumAddress(hex: chainAsset.asset.id, eip55: false)
        let contract = connection.Contract(type: GenericERC20Contract.self, address: contractAddress)
        let ethAddress = try EthereumAddress(rawAddress: address.hexToBytes())
        return try await balanceResult { complete in
            contract.balanceOf(address: ethAddress).call { response, error in
                if let balance = response?["_balance"] as? BigUInt {
                    complete(.success(AccountInfo(ethBalance: balance)))
                } else if let error {
                    complete(.failure(error))
                } else {
                    complete(.success(nil))
                }
            }
        }
    }

    private func balanceResult(
        start: (@escaping (Swift.Result<AccountInfo?, Error>) -> Void) -> Void
    ) async throws -> AccountInfo? {
        let request = EthereumBalanceContinuation()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: AccountInfo? = try await withCheckedThrowingContinuation { continuation in
                if request.install(continuation) {
                    start { request.complete($0) }
                }
            }
            try Task.checkCancellation()
            return result
        } onCancel: {
            request.complete(.failure(CancellationError()))
        }
    }

    private func cache(accountInfo: AccountInfo?, chainAsset: ChainAsset, accountId: AccountId) throws {
        try Task.checkCancellation()
        guard let accountInfo else { return }
        let storagePath = chainAsset.storagePath

        let localKey = try LocalStorageKeyFactory().createFromStoragePath(
            storagePath,
            chainAssetKey: chainAsset.uniqueKey(accountId: accountId)
        )

        try repositoryWrapper.save(data: accountInfo, identifier: localKey)
    }
}

extension EthereumRemoteBalanceFetching: AccountInfoFetchingProtocol {
    func fetch(
        for chainAsset: ChainAsset,
        accountId: AccountId
    ) async throws -> (ChainAsset, AccountInfo?) {
        try Task.checkCancellation()
        guard let address = try? AddressFactory.address(for: accountId, chain: chainAsset.chain) else {
            return (chainAsset, nil)
        }

        switch chainAsset.asset.ethereumType {
        case .normal:
            let accountInfo = try await fetchETHBalance(for: chainAsset, address: address)
            try cache(accountInfo: accountInfo, chainAsset: chainAsset, accountId: accountId)
            return (chainAsset, accountInfo)
        case .erc20, .bep20:
            let accountInfo = try await fetchERC20Balance(for: chainAsset, address: address)
            try cache(accountInfo: accountInfo, chainAsset: chainAsset, accountId: accountId)
            return (chainAsset, accountInfo)
        case .none:
            return (chainAsset, nil)
        }
    }

    func fetch(
        for chainAssets: [ChainAsset],
        wallet: MetaAccountModel
    ) async throws -> [ChainAsset: AccountInfo?] {
        try Task.checkCancellation()
        let balances = try await withThrowingTaskGroup(
            of: (ChainAsset, AccountInfo?)?.self,
            returning: [ChainAsset: AccountInfo?].self
        ) { [weak self] group in
            guard let strongSelf = self else {
                return [:]
            }

            let chainAssets = chainAssets.filter { $0.chain.isEthereum }

            for chainAsset in chainAssets {
                group.addTask {
                    guard let address = wallet.fetch(for: chainAsset.chain.accountRequest())?.toAddress() else {
                        return (chainAsset, nil)
                    }

                    switch chainAsset.asset.ethereumType {
                    case .normal:
                        let accountInfo = try await strongSelf.fetchETHBalance(for: chainAsset, address: address)
                        return (chainAsset, accountInfo)
                    case .erc20, .bep20:
                        let accountInfo = try await strongSelf.fetchERC20Balance(for: chainAsset, address: address)
                        return (chainAsset, accountInfo)
                    case .none:
                        return (chainAsset, nil)
                    }
                }
            }

            var result: [ChainAsset: AccountInfo?] = [:]

            for try await accountInfoByChainAsset in group.compactMap({ $0 }) {
                try Task.checkCancellation()
                let chainAsset = accountInfoByChainAsset.0
                let accountInfo = accountInfoByChainAsset.1
                if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId, let self {
                    try await self.cache(
                        accountInfo: accountInfo,
                        chainAsset: chainAsset,
                        accountId: accountId
                    )
                }

                result[chainAsset] = accountInfo
            }

            return result
        }

        try Task.checkCancellation()
        return balances
    }

    nonisolated func fetch(
        for chainAsset: ChainAsset,
        accountId: AccountId,
        completionBlock: @escaping (ChainAsset, AccountInfo?) -> Void
    ) {
        Task {
            do {
                let result = try await fetch(for: chainAsset, accountId: accountId)
                completionBlock(result.0, result.1)
            } catch {
                completionBlock(chainAsset, nil)
            }
        }
    }

    nonisolated func fetch(
        for chainAssets: [ChainAsset],
        wallet: MetaAccountModel,
        completionBlock: @escaping ([ChainAsset: AccountInfo?]) -> Void
    ) {
        Task {
            do {
                let result = try await fetch(for: chainAssets, wallet: wallet)
                completionBlock(result)
            } catch {
                completionBlock([:])
            }
        }
    }

    func fetchByUniqKey(
        for chainAssets: [ChainAsset],
        wallet: MetaAccountModel
    ) async throws -> [ChainAssetKey: AccountInfo?] {
        let accountInfos = try await fetch(for: chainAssets, wallet: wallet)
        let mapped: [(ChainAssetKey, AccountInfo?)] = accountInfos.compactMap { chainAsset, accountInfo in
            let request = chainAsset.chain.accountRequest()
            guard let accountId = wallet.fetch(for: request)?.accountId else {
                return nil
            }
            let key = chainAsset.uniqueKey(accountId: accountId)
            return (key, accountInfo)
        }
        return Dictionary(uniqueKeysWithValues: mapped)
    }
}

private final class EthereumBalanceContinuation: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AccountInfo?, Error>?
    private var result: Swift.Result<AccountInfo?, Error>?

    func install(_ continuation: CheckedContinuation<AccountInfo?, Error>) -> Bool {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    func complete(_ result: Swift.Result<AccountInfo?, Error>) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
