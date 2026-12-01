import Foundation
import XCTest
@testable import fearless

@MainActor
final class IrohaSessionApprovalTests: IrohaSessionContractCase {
    func testOpenPresentsExactMetadataAndSelectedAccountOnMain() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        XCTAssertEqual(f.output.connectionRequests.count, 1)
        XCTAssertEqual(f.output.connectionRequests[0].0.appMetadata?.name, "Uranai")
        XCTAssertEqual(f.output.connectionRequests[0].1, f.provider.descriptor)
        XCTAssertEqual(f.provider.selectedCalls, 1)
        XCTAssertEqual(f.output.callbacksOnMain, [true])
        XCTAssertTrue(f.provider.signed.isEmpty)
        XCTAssertTrue(f.io.sent.isEmpty)
    }

    func testSelectedAccountFailureClosesWithoutApprovalPrompt() async throws {
        let f = try fixture()
        f.provider.selectedError = IrohaConnectAccountProviderError.walletUnavailable
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        XCTAssertEqual(f.output.closures.count, 1)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectAccountProviderError, .walletUnavailable)
        XCTAssertTrue(f.output.connectionRequests.isEmpty)
    }

    func testApprovalSignsExactBoundPreimageAndSendsCanonicalFrame() async throws {
        let f = try fixture()
        try await f.ready()
        XCTAssertEqual(f.provider.signed.count, 1)
        XCTAssertEqual(f.provider.signed[0].0, try XCTUnwrap(Data(hex: IrohaSessionVectors.approvalPreimageHex)))
        XCTAssertEqual(f.provider.signed[0].1, f.provider.descriptor)
        XCTAssertEqual(f.io.sent, try [XCTUnwrap(Data(hex: IrohaSessionVectors.approvalFrameHex))])
        XCTAssertEqual(f.output.approved, 1)
        XCTAssertTrue(f.output.callbacksOnMain.allSatisfy { $0 })
    }

    func testSubstitutedAccountCannotSignApproval() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        let other = IrohaConnectAccountDescriptor(walletName: "Other", accountID: f.provider.descriptor.accountID, publicKey: f.provider.descriptor.publicKey)
        f.session.approveConnection(for: other)
        await f.settle()
        XCTAssertTrue(f.provider.signed.isEmpty)
        XCTAssertTrue(f.io.sent.isEmpty)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectAccountProviderError, .accountMismatch)
    }

    func testApprovalBeforeOpenCannotAccessSigningMaterial() async throws {
        let f = try fixture()
        try await f.start()
        f.session.approveConnection(for: f.provider.descriptor)
        await f.settle()
        XCTAssertTrue(f.provider.signed.isEmpty)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectAccountProviderError, .accountMismatch)
    }

    func testApprovalSigningFailureNeverSendsOrApproves() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        f.provider.signError = IrohaConnectAccountProviderError.rootMaterialUnavailable
        f.session.approveConnection(for: f.provider.descriptor)
        await f.settle()
        XCTAssertTrue(f.io.sent.isEmpty)
        XCTAssertEqual(f.output.approved, 0)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectAccountProviderError, .rootMaterialUnavailable)
    }

    func testInvalidApprovalSignatureIsRejectedByRealProtocolEngine() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        f.provider.invalidSignature = true
        f.session.approveConnection(for: f.provider.descriptor)
        await f.settle()
        XCTAssertTrue(f.io.sent.isEmpty)
        XCTAssertEqual(f.output.closures[0] as? IrohaConnectError, .invalidSignature)
    }

    func testApprovalSendFailureDoesNotAnnounceApproval() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        f.session.approveConnection(for: f.provider.descriptor)
        await f.settle()
        XCTAssertEqual(f.output.approved, 0)
        let error = NSError(domain: "session.send", code: 44)
        try await f.completeSend(error)
        XCTAssertEqual(f.output.approved, 0)
        XCTAssertTrue((f.output.closures[0] as NSError?) === error)
    }

    func testApprovalSendCompletionAfterCloseCannotAnnounceApproval() async throws {
        let f = try fixture()
        try await f.start()
        try await f.open()
        try await f.frame(IrohaSessionVectors.openFrameHex)
        f.session.approveConnection(for: f.provider.descriptor)
        await f.settle()
        await f.close()
        try await f.completeSend()
        XCTAssertEqual(f.output.approved, 0)
        XCTAssertEqual(f.output.closures.count, 1)
    }

    func testPingReturnsCanonicalPongWithoutSigning() async throws {
        let f = try fixture()
        try await f.ready()
        try await f.frame(IrohaSessionVectors.pingFrameHex)
        XCTAssertEqual(f.io.sent, try [XCTUnwrap(Data(hex: IrohaSessionVectors.approvalFrameHex)), XCTUnwrap(Data(hex: IrohaSessionVectors.pongFrameHex))])
        XCTAssertEqual(f.provider.signed.count, 1)
        try await f.completeSend()
        XCTAssertEqual(f.output.approved, 1)
        XCTAssertTrue(f.output.closures.isEmpty)
    }
}
