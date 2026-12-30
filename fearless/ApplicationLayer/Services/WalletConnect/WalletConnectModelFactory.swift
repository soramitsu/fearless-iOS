import Foundation
import FearlessWalletConnect
import SSFModels

protocol WalletConnectModelFactory {
    func createSessionNamespaces(
        from proposal: Session.Proposal,
        wallets: [MetaAccountModel],
        chains: [ChainModel],
        optionalChainIds: [ChainModel.Id]?
    ) throws -> [String: SessionNamespace]

    func resolveChain(
        for blockchain: Blockchain,
        chains: [ChainModel]
    ) throws -> ChainModel

    func resolveChains(
        for blockchains: Set<Blockchain>,
        chains: [ChainModel]
    ) -> [ChainModel]

    func parseMethod(
        from request: Request
    ) throws -> WalletConnectMethod
}

final class WalletConnectModelFactoryImpl: WalletConnectModelFactory {
    func createSessionNamespaces(
        from proposal: Session.Proposal,
        wallets: [MetaAccountModel],
        chains: [ChainModel],
        optionalChainIds: [ChainModel.Id]?
    ) throws -> [String: SessionNamespace] {
        let resolution = createChainsResolution(from: proposal, chains: chains)
        let selected = Set(optionalChainIds ?? [])
        let optional = resolution.optionalChains.allowed.filter { selected.contains($0.chain.chainId) }
        let approved = resolution.requiredChains.allowed + optional
        let blockchains = approved.map(\.blockchain)
        let accounts = wallets.flatMap {
            createAccounts(wallet: $0, blockchains: blockchains, resolvedChains: approved)
        }
        let entries = Array(proposal.requiredNamespaces.values) + Array((proposal.optionalNamespaces ?? [:]).values)
        return try AutoNamespaces.build(
            sessionProposal: proposal,
            chains: blockchains,
            methods: WalletConnectMethod.allCases.map(\.rawValue) + Array(ProposalNamespace.networkCommands),
            events: entries.flatMap(\.events),
            accounts: accounts,
            selectedOptionalChains: Set(optional.map(\.blockchain))
        )
    }

    func resolveChain(
        for blockchain: Blockchain,
        chains: [ChainModel]
    ) throws -> ChainModel {
        let resolution = resolveChains(from: [blockchain], chains: chains)
        guard let chain = resolution.allowed.first?.chain else {
            throw AutoNamespacesError.requiredChainsNotSatisfied
        }
        return chain
    }

    func resolveChains(
        for blockchains: Set<Blockchain>,
        chains: [ChainModel]
    ) -> [ChainModel] {
        resolveChains(from: blockchains, chains: chains).allowed.map { $0.chain }
    }

    func parseMethod(from request: Request) throws -> WalletConnectMethod {
        guard let method = WalletConnectMethod(rawValue: request.method) else {
            throw AutoNamespacesError.requiredMethodsNotSatisfied
        }
        return method
    }

    // MARK: - Private methods

    private func createChainsResolution(
        from proposal: Session.Proposal,
        chains: [ChainModel]
    ) -> WalletConnectChainsResolution {
        let requiredChains = resolveChains(
            from: proposal.requiredNamespaces.requestedBlockchains,
            chains: chains
        )
        let optionalChains = resolveChains(
            from: proposal.optionalNamespaces.or([:]).requestedBlockchains,
            chains: chains
        )

        let resolution = WalletConnectChainsResolution(
            requiredChains: requiredChains,
            optionalChains: optionalChains
        )

        return resolution
    }

    private func resolveChains(
        from blockchains: Set<Blockchain>,
        chains: [ChainModel]
    ) -> ChainsResolution {
        let resolution = chains.reduce(into: ChainsResolution(allowed: [], forbidden: [])) { partialResult, chain in
            blockchains.forEach { blockchain in
                if
                    let caip2ChainId = Caip2ChainId(raw: blockchain.absoluteString),
                    chain.match(caip2ChainId) {
                    let blockChain = BlockChain(blockchain: blockchain, chain: chain)
                    partialResult.allowed.append(blockChain)
                } else {
                    partialResult.forbidden.insert(blockchain)
                }
            }
        }
        return resolution
    }

    private func createAccounts(
        wallet: MetaAccountModel,
        blockchains: [Blockchain],
        resolvedChains: [BlockChain]
    ) -> [Account] {
        let accounts: [Account] = blockchains.compactMap { blockchain in
            guard
                let blockChain = resolvedChains.first(where: { $0.blockchain == blockchain }),
                let account = wallet.fetch(for: blockChain.chain.accountRequest()),
                let address = account.toAddress()
            else {
                return nil
            }

            return Account(blockchain: blockchain, address: address)
        }
        return accounts
    }
}

extension Dictionary where Key == String, Value == ProposalNamespace {
    var requestedBlockchains: Set<Blockchain> {
        Set(flatMap { $0.value.coveredChains(key: $0.key) })
    }
}
