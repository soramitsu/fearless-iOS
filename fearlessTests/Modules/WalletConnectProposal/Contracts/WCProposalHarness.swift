import UIKit
import SoraFoundation
import FearlessWalletConnect
import XCTest
@testable import fearless

@MainActor
final class WCProposalHarness {
    let data: WCProposalData
    let transport: WCProposalIO
    let router: WCProposalRouter
    let view: WCProposalView
    let logger: WCProposalLogger
    let presenter: WalletConnectProposalPresenter

    init(active: Bool = false, unsupported: Bool = false) throws {
        let data = WCProposalData()
        let transport = WCProposalIO()
        let router = WCProposalRouter()
        let view = WCProposalView()
        let logger = WCProposalLogger()
        self.data = data
        self.transport = transport
        self.router = router
        self.view = view
        self.logger = logger
        let status: WalletConnectProposalPresenter.SessionStatus = active
            ? .active(try data.session())
            : .proposal(try data.proposal(method: unsupported ? "unsupported_method" : "polkadot_signMessage"))
        let model = WalletConnectModelFactoryImpl()
        presenter = WalletConnectProposalPresenter(
            status: status, walletConnectModelFactory: model,
            viewModelFactory: WalletConnectProposalViewModelFactoryImpl(
                status: status,
                walletConnectModelFactory: model
            ),
            dataValidatingFactory: WalletConnectProposalDataValidating(presentable: router), logger: logger,
            interactor: transport, router: router,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en"))
        )
    }

    func load(ready: Bool = true) {
        presenter.didLoad(view: view)
        if ready {
            transport.output?.didReceive(walletsResult: .success(data.wallets))
            transport.output?.didReceive(chainsResult: .success(data.chains))
        }
    }

    func row(_ predicate: (WalletConnectProposalCellModel) -> Bool) throws -> IndexPath {
        let model = try XCTUnwrap(view.models.last)
        let row = try XCTUnwrap(model.cells.firstIndex(where: predicate))
        return IndexPath(row: row, section: 0)
    }

    func selectedWallets() throws -> [String] {
        var model = try XCTUnwrap(view.models.last)
        return model.selectedWalletIds ?? []
    }
}

@MainActor
class WCProposalTestCase: XCTestCase {
    func drain() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func ready(active: Bool = false, unsupported: Bool = false) async throws -> WCProposalHarness {
        let fixture = try WCProposalHarness(active: active, unsupported: unsupported)
        fixture.load()
        await drain()
        return fixture
    }

    func start(_ fixture: WCProposalHarness, action: () -> Void) async {
        let entered = expectation(description: "controlled interactor entered")
        fixture.transport.onEntry = { entered.fulfill() }
        action()
        await fulfillment(of: [entered], timeout: 2)
        fixture.transport.onEntry = nil
    }

    func succeed(_ fixture: WCProposalHarness) async {
        let done = expectation(description: "real presenter reports completion")
        fixture.router.onDone = { done.fulfill() }
        fixture.transport.finish(.success(()))
        await fulfillment(of: [done], timeout: 2)
        fixture.router.onDone = nil
    }

    func noSubmission(_ fixture: WCProposalHarness, action: () -> Void) async {
        let extra = expectation(description: "no duplicate terminal submission")
        extra.isInverted = true
        fixture.transport.onEntry = { extra.fulfill() }
        action()
        await fulfillment(of: [extra], timeout: 0.3)
        fixture.transport.onEntry = nil
    }

    func approved(_ fixture: WCProposalHarness) throws -> [String: SessionNamespace] {
        guard case let .approve(_, namespaces) = try XCTUnwrap(fixture.transport.submitted.first) else {
            XCTFail("Expected approval")
            return [:]
        }
        return namespaces
    }
}
