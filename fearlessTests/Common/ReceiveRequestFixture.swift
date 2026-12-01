import BigInt
import SoraFoundation
import SSFModels
import SSFQRService
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ReceiveRequestFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let asset: ChainAsset
    let qrService = ReceiveRequestQRProbe()
    let shares = ReceiveRequestShareProbe()
    let interactor = ReceiveRequestInteractorProbe()
    let router = ReceiveRequestRouterProbe()
    let view = ReceiveRequestViewProbe()
    let presenter: ReceiveAndRequestAssetPresenter

    init(sora: Bool = false, bokolo: Bool = false) throws {
        let base = AccountFetchingFixture.assets(types: [.normal], sora: sora)[0]
        asset = bokolo ? ChainAsset(chain: base.chain, asset: AssetModel(
            id: "bokolo", name: "Bokolo", symbol: "BOK", precision: 18,
            currencyId: BokoloConstants.bokoloCashAssetCurrencyId,
            isUtility: false, isNative: false, type: .soraAsset
        )) : base
        presenter = try ReceiveAndRequestAssetPresenter(
            wallet: wallet, chainAsset: asset, qrService: qrService, sharingFactory: shares,
            interactor: interactor, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en"))
        )
    }

    func start(_ test: XCTestCase) async {
        await request(test, index: 0) { presenter.didLoad(view: view) }
    }

    func request(_ test: XCTestCase, index: Int, action: () -> Void) async {
        let requested = test.expectation(description: "QR request \(index) entered")
        qrService.gate.onRequest = {
            if $0 == index {
                requested.fulfill()
            }
        }
        action()
        await test.fulfillment(of: [requested], timeout: 2)
    }

    func finish() {
        view.onImage = nil
        router.onError = nil
        qrService.onReturn = nil
        qrService.gate.onRequest = nil
        qrService.gate.finish()
    }

    func address() throws -> String {
        try XCTUnwrap(UniversalWalletAccountAddressResolver.address(for: asset.chain, wallet: wallet))
    }

    func soraInfo(_ index: Int) throws -> SoraQRInfo {
        let request = try XCTUnwrap(qrService.requests.dropFirst(index).first)
        guard case let .addressInfo(info) = request.type else {
            throw NSError(domain: "Expected a Sora payment request", code: 1)
        }
        return info
    }

    func balance(_ value: BigUInt) {
        presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: value)), for: asset)
    }
}

final class ReceiveRequestQRProbe: QRService {
    struct Request { let type: QRType; let size: CGSize }
    private let lock = NSLock()
    private var values: [Request] = []
    var requests: [Request] {
        lock.lock(); defer { lock.unlock() }; return values
    }

    private var returned: ((Int) -> Void)?
    var onReturn: ((Int) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return returned }
        set { lock.lock(); returned = newValue; lock.unlock() }
    }

    let gate = ChainAccountAsyncGate<UIImage>()
    func generate(with qrType: QRType, qrSize: CGSize) async throws -> UIImage {
        let index = record(Request(type: qrType, size: qrSize))
        defer { onReturn?(index) }
        return try await gate.fetch()
    }

    private func record(_ request: Request) -> Int {
        lock.lock(); defer { lock.unlock() }
        let index = values.count
        values.append(request)
        return index
    }

    func extractQrCode(from _: UIImage) throws -> QRMatcherType {
        throw URLError(.unsupportedURL)
    }
}
