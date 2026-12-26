import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class CrossChainScreenBindingTests: XCTestCase {
    func testNetworkModelsPopulateSeparateLabels() throws {
        let fixture = try CrossChainScreenFixture()
        fixture.view
            .didReceive(originSelectNetworkViewModel: SelectNetworkViewModel(
                chainName: "SORA",
                iconViewModel: nil
            ))
        fixture.view
            .didReceive(destSelectNetworkViewModel: SelectNetworkViewModel(
                chainName: "Polkadot",
                iconViewModel: nil
            ))
        XCTAssertEqual(fixture.view.rootView.originSelectNetworkView.subtitle, "SORA")
        XCTAssertEqual(fixture.view.rootView.destSelectNetworkView.subtitle, "Polkadot")
    }

    func testClearedDestinationUsesLocalizedPlaceholder() throws {
        let fixture = try CrossChainScreenFixture()
        fixture.view
            .didReceive(destSelectNetworkViewModel: SelectNetworkViewModel(
                chainName: "Polkadot",
                iconViewModel: nil
            ))
        fixture.view.didReceive(destSelectNetworkViewModel: nil)
        XCTAssertEqual(
            fixture.view.rootView.destSelectNetworkView.subtitle,
            R.string.localizable.commonSelectNetwork(preferredLanguages: ["en"])
        )
    }

    func testLocaleChangeRefreshesUnselectedDestinationPlaceholder() throws {
        let fixture = try CrossChainScreenFixture()
        fixture.view.didReceive(destSelectNetworkViewModel: nil)
        fixture.locale.selectedLocalization = "ja"; fixture.view.applyLocalization()
        XCTAssertEqual(
            fixture.view.rootView.destSelectNetworkView.subtitle,
            R.string.localizable.commonSelectNetwork(preferredLanguages: ["ja"])
        )
    }

    func testLocaleChangePreservesSelectedNetworkName() throws {
        let fixture = try CrossChainScreenFixture()
        fixture.view
            .didReceive(destSelectNetworkViewModel: SelectNetworkViewModel(
                chainName: "Polkadot",
                iconViewModel: nil
            ))
        fixture.locale.selectedLocalization = "ja"; fixture.view.applyLocalization()
        XCTAssertEqual(fixture.view.rootView.destSelectNetworkView.subtitle, "Polkadot")
        XCTAssertEqual(
            fixture.view.rootView.navigationTitleLabel.text,
            R.string.localizable.xcmTitle(preferredLanguages: ["ja"])
        )
    }

    func testClearRecipientDelegatesEmptyAddress() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        XCTAssertTrue(fixture.view.textFieldShouldClear(fixture.view.rootView.searchView.textField))
        XCTAssertEqual(fixture.output.addresses, [""])
    }

    func testReturnOnRecipientPublishesItsCurrentText() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        XCTAssertFalse(fixture.view.textFieldShouldReturn(fixture.view.rootView.searchView.textField))
        XCTAssertEqual(fixture.output.addresses, ["recipient"])
    }

    func testReturnOnAmountDoesNotPublishRecipientText() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        XCTAssertFalse(fixture.view.textFieldShouldReturn(fixture.view.rootView.amountView.textField))
        XCTAssertTrue(fixture.output.addresses.isEmpty)
    }

    func testRecipientDeletionPublishesClearedValue() throws {
        let fixture = try CrossChainScreenFixture(); fixture.ready()
        XCTAssertTrue(fixture.view.textField(
            fixture.view.rootView.searchView.textField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 1),
            replacementString: ""
        ))
        XCTAssertEqual(fixture.output.addresses, [""])
    }

    func testEditingAmountUsesCurrentInputModel() throws {
        let fixture = try CrossChainScreenFixture(); let model = fixture.amount(2)
        fixture.view.didReceive(amountInputViewModel: model)
        XCTAssertFalse(fixture.view.textField(
            fixture.view.rootView.amountView.textField,
            shouldChangeCharactersIn: NSRange(location: 0, length: 1),
            replacementString: "4"
        ))
        XCTAssertEqual(model.decimalAmount, 4)
        XCTAssertEqual(fixture.view.rootView.amountView.inputFieldText, "4")
        NSObject.cancelPreviousPerformRequests(withTarget: fixture.view)
    }

    func testKeyboardLifecycleCreatesAndReleasesHandler() throws {
        let fixture = try CrossChainScreenFixture()
        fixture.view.viewWillAppear(false); XCTAssertNotNil(fixture.view.keyboardHandler)
        XCTAssertEqual(fixture.output.appearances, 1)
        fixture.view.viewDidDisappear(false); XCTAssertNil(fixture.view.keyboardHandler)
    }
}
