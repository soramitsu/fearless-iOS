import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ReceiveRequestQRContractTests: XCTestCase {
    func testCurrentAddressQRCodeUsesExactAddressAndSize() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        guard case let .address(address) = fixture.qrService.requests[0].type
        else { return XCTFail("Expected plain address QR") }
        XCTAssertEqual(address, try fixture.address())
        XCTAssertEqual(fixture.qrService.requests[0].size, CGSize(width: 240, height: 240))
        let image = UIImage()
        let delivered = expectation(description: "Current image delivered")
        fixture.view.onImage = { delivered.fulfill() }
        fixture.qrService.gate.resolve(0, .success(image))
        await fulfillment(of: [delivered], timeout: 1)
        XCTAssertTrue(fixture.view.images.last === image)
    }

    func testCurrentGenerationFailureIsPresented() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        let delivered = expectation(description: "Current QR failure presented")
        fixture.router.onError = { delivered.fulfill() }
        fixture.qrService.gate.resolve(0, .failure(URLError(.cannotDecodeContentData)))
        await fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual((fixture.router.errors.last as? URLError)?.code, .cannotDecodeContentData)
    }

    func testObsoleteImageCannotOverwriteNewAmountImage() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        await fixture.request(self, index: 1) { fixture.presenter.updateAmount(12) }
        let latest = UIImage()
        let delivered = expectation(description: "Latest QR delivered")
        fixture.view.onImage = { delivered.fulfill() }
        fixture.qrService.gate.resolve(1, .success(latest))
        await fulfillment(of: [delivered], timeout: 1)
        let old = expectation(description: "Old QR cannot replace current image"); old.isInverted = true
        fixture.view.onImage = { old.fulfill() }
        let returned = expectation(description: "Held QR generation resumed")
        fixture.qrService.onReturn = {
            if $0 == 0 {
                returned.fulfill()
            }
        }
        fixture.qrService.gate.resolve(0, .success(UIImage()))
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [old], timeout: 1)
        XCTAssertEqual(fixture.view.images.count, 1)
        XCTAssertTrue(fixture.view.images.last === latest)
    }

    func testObsoleteErrorCannotInterruptNewAmountRequest() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        await fixture.request(self, index: 1) { fixture.presenter.updateAmount(12) }
        let old = expectation(description: "Old QR failure suppressed"); old.isInverted = true
        fixture.router.onError = { old.fulfill() }
        let returned = expectation(description: "Held QR generation resumed")
        fixture.qrService.onReturn = {
            if $0 == 0 {
                returned.fulfill()
            }
        }
        fixture.qrService.gate.resolve(0, .failure(URLError(.timedOut)))
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [old], timeout: 1)
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testImageCompletingAfterCloseDoesNotPublish() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        fixture.presenter.close()
        let old = expectation(description: "Closed view does not receive late image"); old.isInverted = true
        fixture.view.onImage = { old.fulfill() }
        let returned = expectation(description: "Held QR generation resumed")
        fixture.qrService.onReturn = {
            if $0 == 0 {
                returned.fulfill()
            }
        }
        fixture.qrService.gate.resolve(0, .success(UIImage()))
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [old], timeout: 1)
        XCTAssertTrue(fixture.view.images.isEmpty)
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testErrorCompletingAfterCloseDoesNotPresent() async throws {
        let fixture = try ReceiveRequestFixture(); defer { fixture.finish() }
        await fixture.start(self)
        fixture.presenter.close()
        let old = expectation(description: "Closed view does not receive late error"); old.isInverted = true
        fixture.router.onError = { old.fulfill() }
        let returned = expectation(description: "Held QR generation resumed")
        fixture.qrService.onReturn = {
            if $0 == 0 {
                returned.fulfill()
            }
        }
        fixture.qrService.gate.resolve(0, .failure(URLError(.timedOut)))
        await fulfillment(of: [returned], timeout: 2)
        await fulfillment(of: [old], timeout: 1)
        XCTAssertTrue(fixture.router.errors.isEmpty)
    }

    func testPendingQRCodeDoesNotRetainDismissedPresenter() async throws {
        var fixture: ReceiveRequestFixture? = try ReceiveRequestFixture()
        await fixture?.start(self)
        let service = try XCTUnwrap(fixture?.qrService)
        defer { service.gate.finish() }
        weak var presenter = fixture?.presenter
        fixture = nil
        XCTAssertNil(presenter)
    }
}
