import Foundation
import SSFModels
import FearlessWalletConnect
import XCTest
@testable import fearless

struct WCProposalData {
    let chains = [WCProposalData.chain("a", name: "Alpha"), WCProposalData.chain("b", name: "Beta")]
    let wallets = [WCProposalData.wallet("alice", marker: 1), WCProposalData.wallet("bob", marker: 2)]

    static func chain(_ marker: String, name: String) -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: String(repeating: marker, count: 64),
            parentId: nil, paraId: nil, name: name, xcm: nil, nodes: [], addressPrefix: 42,
            types: nil, icon: URL(string: "https://example.invalid/icon.png")!, options: nil,
            externalApi: nil, selectedNode: nil, customNodes: nil, iosMinAppVersion: nil, identityChain: nil
        )
    }

    static func wallet(_ name: String, marker: UInt8) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(
            metaId: name, name: name, substrateAccountId: Data(repeating: marker, count: 32),
            substrateCryptoType: 0, substratePublicKey: Data(repeating: marker, count: 32),
            ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
            canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
            networkManagmentFilter: nil, assetsVisibility: [], hasBackup: true, favouriteChainIds: []
        )
    }

    func caip(_ index: Int) -> String { "polkadot:\(chains[index].chainId.prefix(32))" }

    func address(_ wallet: Int, chain: Int = 0) throws -> String {
        try XCTUnwrap(wallets[wallet].fetch(for: chains[chain].accountRequest())?.toAddress())
    }

    func proposal(optional: Bool = true, method: String = "polkadot_signMessage") throws -> Session.Proposal {
        let seed = try JSONEncoder().encode(ScreenSessionFixture.proposal())
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: seed) as? [String: Any])
        let required: [String: Any] = [
            "polkadot": ["chains": [caip(0)], "methods": [method], "events": ["accountsChanged"]]
        ]
        let extra: [String: Any] = [
            "polkadot": ["chains": [caip(1)], "methods": ["polkadot_signTransaction"], "events": ["chainChanged"]]
        ]
        json["requiredNamespaces"] = required
        json["optionalNamespaces"] = optional ? extra : nil
        var internalProposal = try XCTUnwrap(json["proposal"] as? [String: Any])
        internalProposal["requiredNamespaces"] = required
        internalProposal["optionalNamespaces"] = optional ? extra : nil
        json["proposal"] = internalProposal
        return try JSONDecoder().decode(Session.Proposal.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func session(wallet: Int = 0) throws -> Session {
        let proposal = try proposal(optional: false)
        let blockchain = try XCTUnwrap(Blockchain(caip(0)))
        let account = try XCTUnwrap(Account(blockchain: blockchain, address: address(wallet)))
        return Session(
            topic: "fixture-topic", pairingTopic: "fixture-pair", peer: try ScreenSessionFixture.session().peer,
            requiredNamespaces: proposal.requiredNamespaces,
            namespaces: ["polkadot": SessionNamespace(
                chains: [blockchain], accounts: [account], methods: ["polkadot_signMessage"],
                events: ["accountsChanged"]
            )],
            sessionProperties: nil, scopedProperties: nil, expiryDate: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }
}
