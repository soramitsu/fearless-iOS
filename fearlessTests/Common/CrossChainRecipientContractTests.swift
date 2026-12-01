import SSFUtils
import XCTest
@testable import fearless

final class CrossChainRecipientContractTests: XCTestCase {
    func testTypedAddressUpdatesDisplayAndFetch() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.chooseDestination()
        fixture.presenter.searchTextDidChanged(fixture.recipient)
        XCTAssertEqual(fixture.view.recipient?.address, fixture.recipient)
        XCTAssertEqual(fixture.interactor.recipients.last, fixture.recipient)
        XCTAssertEqual(fixture.view.recipient?.isValid, true)
    }

    func testInvalidAddressPreventsConfirmation() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.interactor.addressResult = .invalid(nil)
        fixture.presenter.searchTextDidChanged("invalid"); fixture.presenter.didTapContinueButton()
        XCTAssertEqual(fixture.view.recipient?.isValid, false)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
        XCTAssertFalse(fixture.router.alerts.isEmpty)
    }

    func testSameAddressValidationIsAccepted() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.interactor.addressResult = .sameAddress(fixture.recipient)
        fixture.presenter.didTapContinueButton(); XCTAssertEqual(fixture.router.confirmations.count, 1)
    }

    func testContactSelectionUsesSelectedContactAddress() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didSelect(address: fixture.recipient)
        XCTAssertEqual(fixture.view.recipient?.address, fixture.recipient)
        XCTAssertEqual(fixture.interactor.recipients.last, fixture.recipient)
    }

    func testWalletConnectQrDoesNotReplaceRecipient() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.didFinishWith(scanType: .walletConnect("wc:unused"))
        XCTAssertEqual(fixture.view.recipient?.address, fixture.recipient)
    }

    func testWalletPickerDerivesAddressForDestinationChain() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.chooseDestination()
        fixture.presenter.selectedWallet(fixture.wallet, for: 0)
        let expected = try XCTUnwrap(
            fixture.wallet.fetch(for: fixture.destination.accountRequest())?
                .toAddress()
        )
        XCTAssertEqual(fixture.view.recipient?.address, expected)
        XCTAssertEqual(fixture.interactor.recipients.last, expected)
        XCTAssertEqual(fixture.view.recipient?.isValid, true)
    }

    func testWalletWithoutDestinationAccountCannotReuseOldRecipient() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        fixture.presenter.selectedWallet(fixture.accountWithoutSubstrate(), for: 0)
        XCTAssertEqual(fixture.view.recipient?.isValid, false)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testTypingAfterWalletSelectionClearsWalletSelection() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.chooseDestination()
        fixture.presenter.selectedWallet(fixture.wallet, for: 0)
        fixture.presenter.searchTextDidChanged(fixture.recipient)
        fixture.presenter.didTapMyWalletsButton()
        XCTAssertNil(fixture.router.selectedWallet)
        XCTAssertEqual(fixture.view.recipient?.address, fixture.recipient)
    }

    func testRecipientChangeWaitsForNewDestinationBalance() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        let address = try AddressFactory.address(
            for: Data(repeating: 7, count: 32),
            chainFormat: fixture.destination.chainFormat
        )
        fixture.presenter.searchTextDidChanged(address)
        XCTAssertEqual(fixture.view.loading.last, true)
    }

    func testEmptyRecipientDoesNotFetchDestinationBalance() throws {
        let fixture = try CrossChainPresenterFixture(); try fixture.ready()
        let count = fixture.interactor.recipients.count
        fixture.presenter.searchTextDidChanged("")
        XCTAssertEqual(fixture.interactor.recipients.count, count)
        fixture.presenter.didTapContinueButton(); XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testBackDismissesCurrentScreen() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.presenter.didTapBackButton()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testHistoryReceivesCurrentOriginAsset() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.presenter.didTapHistoryButton()
        XCTAssertEqual(fixture.router.histories.first?.chainAssetId, fixture.origin.chainAssetId)
    }

    func testScanDelegatesOnce() throws {
        let fixture = try CrossChainPresenterFixture(); fixture.presenter.didTapScanButton()
        XCTAssertEqual(fixture.router.scans, 1)
    }
}
