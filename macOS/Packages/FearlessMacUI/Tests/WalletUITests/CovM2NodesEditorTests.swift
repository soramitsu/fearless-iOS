import AppKit
import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// A node service whose answers the test controls.
final class CovM2NodeService: NodeServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ChainNode]
    private var selected: ChainNode?
    private var addFailure: Error?
    private var loadGate: CheckedContinuation<Void, Never>?
    private var gatesLoads = false

    init(nodes: [ChainNode], selected: ChainNode? = nil) {
        stored = nodes
        self.selected = selected
    }

    func failAdds(with error: Error?) { lock.withLock { addFailure = error } }

    func gateLoads() { lock.withLock { gatesLoads = true } }

    func openLoads() {
        let gate: CheckedContinuation<Void, Never>? = lock.withLock {
            gatesLoads = false
            defer { loadGate = nil }
            return loadGate
        }
        gate?.resume()
    }

    func nodes(for chainID: ChainID) async -> [ChainNode] {
        if lock.withLock({ gatesLoads }) {
            await withCheckedContinuation { continuation in
                let resumeNow: Bool = lock.withLock {
                    guard gatesLoads else { return true }
                    loadGate = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        }
        return lock.withLock { stored }
    }

    func selectedNode(for chainID: ChainID) async -> ChainNode? { lock.withLock { selected } }

    func selectNode(_ node: ChainNode?, for chainID: ChainID) async { lock.withLock { selected = node } }

    func addCustomNode(name: String, url: URL, for chainID: ChainID) async throws -> ChainNode {
        if let error = lock.withLock({ addFailure }) { throw error }
        let node = ChainNode(name: name.isEmpty ? (url.host ?? "Custom") : name, url: url, isCustom: true)
        lock.withLock { stored.append(node) }
        return node
    }

    func removeCustomNode(_ node: ChainNode, for chainID: ChainID) async {
        lock.withLock {
            stored.removeAll { $0.id == node.id }
            if selected?.id == node.id { selected = nil }
        }
    }
}

struct CovM2NodeError: LocalizedError {
    var errorDescription: String? { "The node answered for another network." }
}

/// The node editor: automatic or chosen node, adding, checking and removing.
extension CovM2 {
    @MainActor
    @Suite struct CovM2NodesEditorTests {
        private static let size = CGSize(width: 360, height: 520)
        private let chain = PreviewCatalog.polkadot

        private func makeService() -> CovM2NodeService {
            CovM2NodeService(nodes: [
                ChainNode(name: "Node A", url: URL(string: "wss://a.example.org")!, isCustom: false),
                ChainNode(name: "My Node", url: URL(string: "wss://b.example.org")!, isCustom: true)
            ])
        }

        @Test func listsAutomaticAndEveryNodeAndSelectsOne() async throws {
            let service = makeService()
            let model = NodesModel(nodeService: service)
            await model.load(chain)
            let host = CovM2Host(NodesEditorView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            let tree = host.tree
            #expect(tree.elements.contains { $0.label == "Automatic" && $0.value.hasPrefix("Selected.") })
            #expect(tree.elements.contains { $0.label == "Node A" && $0.value == "wss://a.example.org" })
            #expect(tree.elements.contains { $0.label == "My Node" })
            #expect(tree.hasFragment("Custom"))
            #expect(tree.elements.contains { $0.label == "Remove My Node" })
            #expect(!tree.elements.contains { $0.label == "Remove Node A" })
            #expect(tree.button("Add Custom Node…")?.enabled == true)

            let nodeA = try #require(tree.elements.first { $0.label == "Node A" && $0.isButton })
            #expect(nodeA.press())
            #expect(await waitUntil { model.selectedNodeID == "wss://a.example.org" })
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Node A" && $0.value.hasPrefix("Selected.") } })
            #expect(await service.selectedNode(for: chain.id)?.id == "wss://a.example.org")

            let automatic = try #require(host.tree.elements.first { $0.label == "Automatic" && $0.isButton })
            #expect(automatic.press())
            #expect(await waitUntil { model.selectedNodeID == nil })
        }

        @Test func removingACustomNodeUpdatesTheList() async throws {
            let service = makeService()
            let model = NodesModel(nodeService: service)
            await model.load(chain)
            await model.select("wss://b.example.org")
            let host = CovM2Host(NodesEditorView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            let remove = try #require(host.tree.elements.first { $0.label == "Remove My Node" })
            #expect(remove.press())
            #expect(await waitUntil { !model.nodes.contains { $0.id == "wss://b.example.org" } && model.selectedNodeID == nil }, "removing the node in use falls back to automatic")
            #expect(await host.waitFor { !$0.elements.contains { $0.label == "My Node" } })
        }

        @Test func addFormValidatesTheAddressBeforeChecking() async throws {
            let service = makeService()
            let model = NodesModel(nodeService: service)
            await model.load(chain)
            let host = CovM2Host(NodesEditorView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            #expect(await host.press("Add Custom Node…"))
            #expect(model.isAddingNode)
            #expect(await host.waitFor { $0.hasFragment("New node") })
            var tree = host.tree
            #expect(tree.elements.contains { $0.label == "Node name" })
            #expect(tree.elements.contains { $0.label == "Node address" })
            #expect(tree.hasFragment("Fearless checks that the node answers for this network before saving it."))
            #expect(tree.button("Add Node")?.enabled == false)

            model.newNodeURL = "not a url"
            #expect(await host.waitFor { $0.hasFragment("Enter a full address such as wss://node.example.org.") })
            model.newNodeURL = "https://c.example.org"
            #expect(await host.waitFor { $0.hasFragment("Polkadot nodes use wss:// or ws://.") })
            model.newNodeURL = "wss://a.example.org"
            #expect(await host.waitFor { $0.hasFragment("This node is already in the list.") })
            model.newNodeURL = "wss://c.example.org"
            #expect(await host.waitFor { $0.button("Add Node")?.enabled == true })
            tree = host.tree
            #expect(!tree.hasFragment("This node is already in the list."))

            // The engine refuses it: the reason is shown and the form stays open.
            service.failAdds(with: CovM2NodeError())
            #expect(await host.press("Add Node"))
            #expect(await waitUntil { model.addError != nil && !model.isChecking })
            #expect(await host.waitFor { $0.hasFragment("The node answered for another network.") })
            #expect(model.isAddingNode)

            // Accepted: the form closes and the node is listed.
            service.failAdds(with: nil)
            model.newNodeName = "Third"
            #expect(await host.press("Add Node"))
            #expect(await waitUntil { !model.isAddingNode })
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Third" } })
            #expect(model.nodes.contains { $0.name == "Third" && $0.isCustom })
        }

        @Test func cancelClosesTheAddForm() async throws {
            let model = NodesModel(nodeService: makeService())
            await model.load(PreviewCatalog.ethereum)
            let host = CovM2Host(NodesEditorView(model: model), size: Self.size)
            defer { host.close() }
            model.beginAdd()
            #expect(await host.waitFor { $0.button("Cancel") != nil })
            // EVM nodes may use https.
            model.newNodeURL = "ftp://x.example.org"
            #expect(await host.waitFor { $0.hasFragment("Ethereum nodes use https:// or http:// or wss:// or ws://.") })
            #expect(await host.press("Cancel"))
            #expect(!model.isAddingNode)
            #expect(model.newNodeURL.isEmpty)
            #expect(await host.waitFor { $0.button("Add Custom Node…") != nil })
        }

        @Test func showsLoadingUntilTheNodesArrive() async throws {
            let service = makeService()
            service.gateLoads()
            let model = NodesModel(nodeService: service)
            let host = CovM2Host(NodesEditorView(model: model), size: Self.size)
            defer { host.close() }
            let loading = Task { await model.load(chain) }
            #expect(await waitUntil { model.isLoading })
            #expect(await host.waitFor { $0.hasFragment("Loading nodes…") })
            service.openLoads()
            await loading.value
            #expect(await host.waitFor { $0.elements.contains { $0.label == "Node A" } })
            #expect(!host.tree.hasFragment("Loading nodes…"))
        }

        @Test func withoutANetworkAddingIsDisabled() async throws {
            let model = NodesModel(nodeService: makeService())
            await model.load(nil)
            let host = CovM2Host(NodesEditorView(model: model), size: Self.size)
            defer { host.close() }
            await host.settle()
            #expect(host.tree.button("Add Custom Node…")?.enabled == false)
            #expect(model.nodes.isEmpty)
            #expect(model.urlProblem == nil)
        }
    }
}
