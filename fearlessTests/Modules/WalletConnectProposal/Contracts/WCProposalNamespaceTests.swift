import FearlessWalletConnect
import XCTest
@testable import fearless

final class WCProposalNamespaceTests: XCTestCase {
    private let data = WCProposalData()
    private let factory = WalletConnectModelFactoryImpl()

    func testRequiredAndChosenOptionalChainsProduceExactAccountScopes() throws {
        let namespaces = try factory.createSessionNamespaces(
            from: data.proposal(), wallets: data.wallets, chains: data.chains,
            optionalChainIds: [data.chains[1].chainId]
        )
        let namespace = try XCTUnwrap(namespaces["polkadot"])
        let expected = try Set([0, 1].flatMap { wallet in
            try [0, 1].map { chain in
                let address = try data.address(wallet, chain: chain)
                return data.caip(chain) + ":" + address
            }
        })
        XCTAssertEqual(Set(namespace.accounts.map(\.absoluteString)), expected)
        XCTAssertEqual(namespace.methods, ["polkadot_signMessage", "polkadot_signTransaction"])
        XCTAssertEqual(namespace.events, ["accountsChanged", "chainChanged"])
    }

    func testNilOptionalSelectionExcludesItsAccountsMethodsAndEvents() throws {
        let namespaces = try factory.createSessionNamespaces(
            from: data.proposal(), wallets: [data.wallets[0]], chains: data.chains, optionalChainIds: nil
        )
        let namespace = try XCTUnwrap(namespaces["polkadot"])
        XCTAssertEqual(namespace.accounts.map(\.absoluteString), [data.caip(0) + ":" + (try data.address(0))])
        XCTAssertEqual(namespace.methods, ["polkadot_signMessage"])
        XCTAssertEqual(namespace.events, ["accountsChanged"])
    }

    func testUnknownOptionalChainIdCannotGrantItsAccount() throws {
        let namespaces = try factory.createSessionNamespaces(
            from: data.proposal(), wallets: [data.wallets[0]], chains: data.chains, optionalChainIds: ["unknown"]
        )
        let namespace = try XCTUnwrap(namespaces["polkadot"])
        XCTAssertEqual(namespace.accounts.map { $0.blockchain.absoluteString }, [data.caip(0)])
        XCTAssertEqual(namespace.methods, ["polkadot_signMessage"])
    }

    func testMissingRequiredWalletThrowsWithoutInventingAccounts() throws {
        XCTAssertThrowsError(try factory.createSessionNamespaces(
            from: data.proposal(), wallets: [], chains: data.chains, optionalChainIds: nil
        )) { XCTAssertEqual($0.localizedDescription, AutoNamespacesError.requiredAccountsNotSatisfied.localizedDescription) }
    }

    func testMissingRequiredChainThrowsDespiteAvailableOptionalChain() throws {
        XCTAssertThrowsError(try factory.createSessionNamespaces(
            from: data.proposal(), wallets: data.wallets, chains: [data.chains[1]],
            optionalChainIds: [data.chains[1].chainId]
        )) { XCTAssertEqual($0.localizedDescription, AutoNamespacesError.requiredChainsNotSatisfied.localizedDescription) }
    }

    func testResolutionMatchesCaipChainIdentityAndPreservesCatalogueOrder() throws {
        let required = try XCTUnwrap(Blockchain(data.caip(0)))
        let optional = try XCTUnwrap(Blockchain(data.caip(1)))
        XCTAssertEqual(
            factory.resolveChains(for: [required, optional], chains: data.chains).map(\.chainId),
            data.chains.map(\.chainId)
        )
        XCTAssertEqual(try factory.resolveChain(for: optional, chains: data.chains).chainId, data.chains[1].chainId)
    }

    func testUnrecognizedNamespaceCannotResolveAKnownChain() throws {
        let foreign = try XCTUnwrap(Blockchain("eip155:1"))
        XCTAssertTrue(factory.resolveChains(for: [foreign], chains: data.chains).isEmpty)
        XCTAssertThrowsError(try factory.resolveChain(for: foreign, chains: data.chains))
    }
}
